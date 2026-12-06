Describe 'JSON export add-on (#26)'
  # Export is a serializer over values (#20). The CLIs' json operation parses
  # a document with a resolver, then exports its values; the shell library's
  # yamx_json exports parse records. It accepts exactly the typed value range,
  # and raw scalars are strings.
  json_doc() { cli_input json "$@"; }

  Describe 'format'
    Skip if 'YAM(B) examples' without_b

    It 'writes insertion order, two-space indentation and one final LF'
      Data
        #|name: YAMX
        #|count: -42
        #|items:
        #|  - true
        #|  - null
        #|  -
        #|    k: v
      End
      When call json_doc --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "name": "YAMX",' '  "count": -42,' '  "items": [' \
        '    true,' '    null,' '    {' '      "k": "v"' '    }' '  ]' '}')"
      The stderr should be blank
    End

    It 'writes a quoted key as its bare text, which needs no JSON escape (#22)'
      Data
        #|"123": a
        #|"a: b # c":
        #|  " x ": 1
      End
      When call json_doc --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "123": "a",' '  "a: b # c": {' '    " x ": 1' '  }' '}')"
      The stderr should be blank
    End

    It 'escapes every TAB of a run, and TABs at either end'
      Data printf '%s\n' 'v: "\t\ta\t\t\tb\t"'
      When call json_doc --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "v": "\t\ta\t\t\tb\t"' '}')"
    End

    It 'writes UTF-8 raw and escapes TAB and CR in typed strings (#22)'
      Data printf '%s\n' 'tab: "a\tb"' 'cr: "a\rb"' "cafe: \"caf$(printf '\303\251')\""
      When call json_doc --resolver typed
      The status should be success
      The output should eq "$(printf '%b' '{\n  "tab": "a\\tb",\n  "cr": "a\\rb",\n  "cafe": "caf\0303\0251"\n}')"
      The stderr should be blank
    End

    It 'writes empty collections as {} and []'
      Data
        #|- {}
        #|- []
        #|-
        #|  - {}
      End
      When call json_doc --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '[' '  {},' '  [],' '  [' '    {}' '  ]' ']')"
    End

    Context 'empty roots'
      Parameters
        '{}'
        '[]'
      End
      It "writes the empty root $1 as $1"
        Data "$1"
        When call json_doc --resolver typed
        The status should be success
        The output should eq "$1"
      End
    End

    It 'exports raw scalars as strings with their quotes, escaping only " and \'
      Data
        #|plain: yes
        #|quoted: "a\"b"
        #|path: C:\tools
        #|number: 9.3
      End
      When call json_doc --resolver raw
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "plain": "yes",' '  "quoted": "\"a\\\"b\"",' \
        '  "path": "C:\\tools",' '  "number": "9.3"' '}')"
    End

    It 'treats __proto__ and constructor as ordinary keys'
      Data
        #|__proto__:
        #|  constructor: x
      End
      When call json_doc --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "__proto__": {' '    "constructor": "x"' '  }' '}')"
    End

    It 'exports typed values, keeping a separator inside a string'
      Data
        #|name: YAMX
        #|port: 8080
        #|debug: false
        #|proxy: null
        #|tags:
        #|  - "yes"
        #|  - a|b
      End
      When call json_doc --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "name": "YAMX",' '  "port": 8080,' '  "debug": false,' \
        '  "proxy": null,' '  "tags": [' '    "yes",' '    "a|b"' '  ]' '}')"
    End

    It 'publishes nothing when the document is invalid'
      Data
        #|a: 1
        #|b: yes
      End
      When call json_doc --resolver typed
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SPELLING line 2:'
    End
  End

  Describe 'YAM(M) documents'
    Skip if 'YAM(M) examples' without_m

    It 'exports typed values'
      Data
        #|name: "yamx"
      End
      When call json_doc --profile M --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "name": "yamx"' '}')"
    End

    It 'exports raw values, which keep their quotes, though M cannot write them'
      Data
        #|name: "yamx"
      End
      When call json_doc --profile M --resolver raw
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "name": "\"yamx\""' '}')"
    End
  End

  Describe 'the shell library over records'
    Skip if 'the shell library only' not_shell
    Skip if 'YAM(B) examples' without_b
    json() {
      input="$SHELLSPEC_TMPBASE/json-input"
      cat > "$input"
      library 'yamx_json "$@"' "$@" "$input"
    }

    It 'exports an int record holding -0 as 0, as typed generate writes it (#29)'
      Data printf '%b' '0|map||\n1|int|zero|-0\n'
      When call json
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "zero": 0' '}')"
      The stderr should be blank
    End

    # Late failures prove that nothing reaches stdout before the check passes.
    Context 'values outside the typed range, and invalid records'
      Parameters
        '1|int|v|9007199254740992' 'E_RANGE'
        '1|int|v|-9007199254740992' 'E_RANGE'
        '1|float|v|1.5' 'E_VALUE'
        '1|date|v|2026-11-27' 'E_VALUE'
        '1|str|a"b|x' 'E_KEY'
      End
      It "rejects <$1> with $2 on its record line"
        Data printf '0|map||\n1|str|ok|x\n%s\n' "$1"
        When call json
        The status should eq 1
        The output should be blank
        The stderr should start with "$2 line 3:"
      End
    End

    It 'fails clearly when yamx.sh was not sourced first'
      unsourced() {
        printf '0|map||\n' | "${YAMX_SHELL:-sh}" -c '. "$0/yamx-json.sh" && yamx_json -' "${YAMX_DIR:-src}"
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
      When call library 'yamx_json "$1"' "$SHELLSPEC_TMPBASE/missing"
      The status should eq 2
      The output should be blank
      The stderr should eq 'E_IO: expected a readable regular file or -'
    End

    It 'exports long keys and values'
      # 2 + quoted key (501 + 2) + 2 + quoted, escaped value (1000 + 2).
      # Records are at most 2,048 bytes (core_spec.sh, size caps).
      long() {
        key=k$(printf '%500s' '' | tr ' ' 'x')
        value=$(printf '%500s' '' | tr ' ' '"')
        printf '0|map||\n1|str|%s|%s\n' "$key" "$value" | json | awk '{ print length($0) }'
      }
      When call long
      The status should be success
      The output should eq "$(printf '%s\n' 1 1509 1)"
    End

    It 'reads standard input and any separator, keeping it inside the value'
      Data printf '%b' '0;map;;\n1;scalar;a;x;y\n'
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

    It 'exports TAB and CR in strings as \t and \r, with any separator (#22)'
      tab_string() {
        printf '0\tmap\t\t\n1\tstr\tv\ta\tb\n' | json --sep "$(printf '\t')" &&
          printf '0|map||\n1|str|v|a\tb\rc\n' | json
      }
      When call tab_string
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "v": "a\tb"' '}' '{' '  "v": "a\tb\rc"' '}')"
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
