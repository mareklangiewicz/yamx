Describe 'Next JSON export add-on (#26)'
  # Export is a serializer over values (#20): the input here is parse records,
  # which shell exports directly and the JS and Lua drivers turn into values
  # first. It accepts exactly the typed value range; raw scalars are strings.
  json() {
    input="$SHELLSPEC_TMPBASE/json-input"
    cat > "$input"
    case ${YAMX_IMPL:-shell} in
      js) node spec/next/driver.mjs "$@" json "$input" ;;
      lua) "${YAMX_LUA:-lua5.1}" spec/next/driver.lua "$@" json "$input" ;;
      *) "${YAMX_SHELL:-sh}" -c '. ./src/next/yamx.sh && . ./src/next/yamx-json.sh && yamx_json "$@"' \
        sh "$@" "$input" ;;
    esac
  }

  Describe 'format'
    It 'writes insertion order, two-space indentation and one final LF'
      Data
        #|0|map||
        #|1|str|name|YAMX
        #|1|int|count|-42
        #|1|seq|items|
        #|2|bool||true
        #|2|null||
        #|2|map||
        #|3|str|k|v
      End
      When call json
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "name": "YAMX",' '  "count": -42,' '  "items": [' \
        '    true,' '    null,' '    {' '      "k": "v"' '    }' '  ]' '}')"
      The stderr should be blank
    End

    It 'writes empty collections as {} and [], including an empty root'
      Data
        #|0|seq||
        #|1|map||
        #|1|seq||
        #|1|seq||
        #|2|map||
      End
      When call json
      The status should be success
      The output should eq "$(printf '%s\n' '[' '  {},' '  [],' '  [' '    {}' '  ]' ']')"
    End

    Context 'empty roots'
      Parameters
        map '{}'
        seq '[]'
      End
      It "writes an empty $1 root as $2"
        Data printf '0|%s||\n' "$1"
        When call json
        The status should be success
        The output should eq "$2"
      End
    End

    It 'exports raw scalars as strings with their quotes, escaping only " and \'
      Data
        #|0|map||
        #|1|scalar|plain|yes
        #|1|scalar|quoted|"a\"b"
        #|1|str|path|C:\tools
        #|1|scalar|number|9.3
      End
      When call json
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "plain": "yes",' '  "quoted": "\"a\\\"b\"",' \
        '  "path": "C:\\tools",' '  "number": "9.3"' '}')"
    End

    It 'treats __proto__ and constructor as ordinary keys'
      Data
        #|0|map||
        #|1|map|__proto__|
        #|2|str|constructor|x
      End
      When call json
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "__proto__": {' '    "constructor": "x"' '  }' '}')"
    End

    It 'exports a typed parse of a document'
      typed_records() {
        case ${YAMX_IMPL:-shell} in
          js) node spec/next/driver.mjs --resolver typed parse "$1" ;;
          lua) "${YAMX_LUA:-lua5.1}" spec/next/driver.lua --resolver typed parse "$1" ;;
          *) "${YAMX_SHELL:-sh}" -c '. ./src/next/yamx.sh && yamx_parse --resolver src/next/yamx-typed.awk "$1"' \
            sh "$1" ;;
        esac
      }
      typed_document() {
        printf 'name: YAMX\nport: 8080\ndebug: false\nproxy: null\ntags:\n  - "yes"\n  - a|b\n' > "$SHELLSPEC_TMPBASE/doc"
        typed_records "$SHELLSPEC_TMPBASE/doc" | json
      }
      When call typed_document
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "name": "YAMX",' '  "port": 8080,' '  "debug": false,' \
        '  "proxy": null,' '  "tags": [' '    "yes",' '    "a|b"' '  ]' '}')"
    End
  End

  Describe 'rejections'
    # Late failures prove that nothing reaches stdout before the check passes.
    Context 'values outside the typed range, and invalid records'
      Parameters
        '1|int|v|9007199254740992' 'E_RANGE'
        '1|int|v|-9007199254740992' 'E_RANGE'
        '1|float|v|1.5' 'E_VALUE'
        '1|date|v|2026-11-27' 'E_VALUE'
        '1|str|1v|x' 'E_KEY'
      End
      It "rejects <$1> with $2 on its record line"
        Data printf '0|map||\n1|str|ok|x\n%s\n' "$1"
        When call json
        The status should eq 1
        The output should be blank
        The stderr should start with "$2 line 3:"
      End
    End
  End

  Describe 'shell library'
    Skip if 'the shell library only' [ "${YAMX_IMPL:-shell}" != shell ]

    It 'fails clearly when yamx.sh was not sourced first'
      unsourced() {
        printf '0|map||\n' | "${YAMX_SHELL:-sh}" -c '. ./src/next/yamx-json.sh && yamx_json -'
      }
      When call unsourced
      The status should eq 2
      The output should be blank
      The stderr should eq 'E_IO: source yamx.sh before yamx-json.sh'
    End

    Context 'usage and I/O errors exit 2 with no output'
      Parameters
        '--sep a' 'unsupported separator'
        '--sep ||' 'unsupported separator'
        'extra' 'usage: yamx_json'
      End
      It "for <$1>"
        Data '0|map||'
        When call json $1
        The status should eq 2
        The output should be blank
        The stderr should include "$2"
      End
    End

    It 'reports a missing file as an I/O error'
      When call "${YAMX_SHELL:-sh}" -c '. ./src/next/yamx.sh && . ./src/next/yamx-json.sh && yamx_json "$1"' \
        sh "$SHELLSPEC_TMPBASE/missing"
      The status should eq 2
      The output should be blank
      The stderr should eq 'E_IO: expected a readable regular file or -'
    End

    It 'exports long keys and values'
      # 2 + quoted key (4001 + 2) + 2 + quoted, escaped value (8000 + 2).
      long() {
        key=k$(printf '%4000s' '' | tr ' ' 'x')
        value=$(printf '%4000s' '' | tr ' ' '"')
        printf '0|map||\n1|str|%s|%s\n' "$key" "$value" | json | awk '{ print length($0) }'
      }
      When call long
      The status should be success
      The output should eq "$(printf '%s\n' 1 12009 1)"
    End

    It 'reads standard input and any separator, keeping it inside the value'
      Data printf '0;map;;\n1;scalar;a;x;y\n'
      When call json --sep ';'
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "a": "x;y"' '}')"
    End

    # JS Maps cannot hold these records; the core's record checker rejects them.
    It 'rejects duplicate keys and missing parents as generate does'
      invalid() {
        printf '0|map||\n1|str|a|x\n1|str|a|y\n' | json
        printf '0|map||\n1|str|a|x\n2|str|v|x\n' | json
      }
      When call invalid
      The status should eq 1
      The output should be blank
      The stderr should eq "$(printf '%s\n' 'E_DUPLICATE line 3: duplicate mapping key' \
        'E_SYNTAX line 3: missing parent collection')"
    End

    It 'rejects a string with a TAB, which only a TAB separator lets through, with E_STRING'
      tab_string() { printf '0\tmap\t\t\n1\tstr\tv\ta\tb\n' | json --sep "$(printf '\t')"; }
      When call tab_string
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_STRING line 2:'
    End

    It 'leaves no workspace behind'
      clean() {
        TMPDIR=$SHELLSPEC_TMPBASE/jsontmp && mkdir -p "$TMPDIR" && export TMPDIR
        printf '0|map||\n' | json > /dev/null
        printf '0|map||\n1|int|v|x\n' | json 2> /dev/null
        ls -A "$TMPDIR"
      }
      When call clean
      The output should be blank
    End
  End
End
