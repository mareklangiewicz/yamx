Describe 'Next core parser and raw resolver (#24)'
  # The shell implementation is the sourced library; JS and Lua run through
  # test drivers that print the same records (spec/next/driver.*).
  run_core() {
    input="$SHELLSPEC_TMPBASE/core-input"
    cat > "$input"
    operation=$1
    shift
    case ${YAMX_IMPL:-shell} in
      js) node spec/next/driver.mjs "$@" "$operation" "$input" ;;
      lua) "${YAMX_LUA:-lua5.1}" spec/next/driver.lua "$@" "$operation" "$input" ;;
      *) "${YAMX_SHELL:-sh}" -c '. ./src/next/yamx.sh && operation=$1 && shift && "yamx_$operation" "$@"' \
        sh "$operation" "$@" "$input" ;;
    esac
  }
  # Generate needs a resolver; the drivers always use raw.
  run_generate() {
    case ${YAMX_IMPL:-shell} in
      js|lua) run_core generate "$@" ;;
      *) run_core generate --resolver raw "$@" ;;
    esac
  }

  Describe 'scalars are exact source text'
    It 'keeps every scalar verbatim, quotes and escapes included, and never judges its spelling'
      Data
        #|name: YAMX
        #|quoted: "a\"b # not a comment"
        #|odd: "\q"
        #|empty: ""
        #|count: 9.3
        #|flag: True
        #|norway: NO
        #|tilde: ~
        #|sign: -5
        #|plus: +1
        #|hex: 0x1F
        #|inf: .inf
        #|home: $HOME
        #|path: C:\tools
      End
      When call run_core parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|name|YAMX' '1|scalar|quoted|"a\"b # not a comment"' \
        '1|scalar|odd|"\q"' '1|scalar|empty|""' '1|scalar|count|9.3' '1|scalar|flag|True' '1|scalar|norway|NO' \
        '1|scalar|tilde|~' '1|scalar|sign|-5' '1|scalar|plus|+1' '1|scalar|hex|0x1F' '1|scalar|inf|.inf' \
        '1|scalar|home|$HOME' '1|scalar|path|C:\tools')"
      The stderr should be blank
    End

    It 'ends a plain scalar at a spaced comment and drops trailing spaces, keeping other hashes and colons'
      Data
        #|url: https://example.org/a#fragment   # comment
        #|time: 12:30
        #|wide:    spaced   words
        #|pipe: a|b
        #|quote: say "hi"
        #|apostrophe: Marek's
      End
      When call run_core parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|url|https://example.org/a#fragment' '1|scalar|time|12:30' \
        '1|scalar|wide|spaced   words' '1|scalar|pipe|a|b' '1|scalar|quote|say "hi"' "1|scalar|apostrophe|Marek's")"
      The stderr should be blank
    End

    It 'allows only spaces and a comment after a closing quote'
      Data
        #|a: "x"
        #|b: "x" # comment
        #|c: "#"
      End
      When call run_core parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|a|"x"' '1|scalar|b|"x"' '1|scalar|c|"#"')"
      The stderr should be blank
    End
  End

  Describe 'rejected scalars'
    Context 'indicators and quotes'
      # Indicators cannot start a plain scalar, so YAML constructs outside the
      # profile fail loudly instead of being read as strings.
      Parameters
        "name: 'single'"
        'name: "unclosed'
        'name: "x"y'
        'name: "x"#comment'
        'name: "consumed\"'
        'name: ? x'
        'name: , x'
        'name: [a, b]'
        'name: [1]'
        'name: {a: b}'
        'name: {} x'
        'name: &anchor value'
        'name: *alias'
        'name: !!str value'
        'name: |'
        'name: >'
        'name: %x'
        'name: @x'
        'name: `x`'
        'name: - x'
        'name: -'
        'name: a: b'
        'name: a:'
      End
      It "rejects <$1> on its line"
        Data "$1"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_SYNTAX line 1:'
      End
    End
  End

  Describe 'keys are plain, fixed by the core'
    It 'accepts letters, digits and _ $ . / - after a first letter, _, $ or /'
      Data
        #|$schema: a
        #|/path/to: b
        #|Name.v2-x_y: c
        #|_: d
        #|Yesno: e
      End
      When call run_core parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|$schema|a' '1|scalar|/path/to|b' \
        '1|scalar|Name.v2-x_y|c' '1|scalar|_|d' '1|scalar|Yesno|e')"
      The stderr should be blank
    End

    Context 'excluded and malformed keys'
      Parameters
        'null: x'
        'TRUE: x'
        'False: x'
        'Yes: x'
        'NO: x'
        'On: x'
        'off: x'
        'Y: x'
        'n: x'
        '1a: x'
        '.inf: x'
        '-a: x'
        '"a": x'
        'a b: x'
        'a#b: x'
        ': x'
        '\a: x'
        'a\b: x'
      End
      It "rejects the key in <$1>"
        Data "$1"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_KEY line 1:'
      End
    End
  End

  Describe 'structure keeps the B layout rules'
    It 'emits preorder records for nesting, sequences and empty collections'
      Data
        #|# ignored
        #|items:
        #|  - shell
        #|  -
        #|    count: -12
        #|    empty: []
        #|  - {} # comment
        #|
        #|last: x
      End
      When call run_core parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|seq|items|' '2|scalar||shell' '2|map||' \
        '3|scalar|count|-12' '3|seq|empty|' '2|map||' '1|scalar|last|x')"
      The stderr should be blank
    End

    Context 'empty roots'
      Parameters
        '{}' '0|map||'
        '[] # empty' '0|seq||'
      End
      It "accepts the empty root <$1>"
        Data "$1"
        When call run_core parse
        The status should be success
        The output should eq "$2"
      End
    End

    It 'allows the same key in different maps'
      Data
        #|left:
        #|  name: one
        #|right:
        #|  name: one
      End
      When call run_core validate
      The status should be success
      The output should be blank
      The stderr should be blank
    End

    It 'reports physical source lines for duplicate keys'
      Data
        #|name: one
        #|# ignored
        #|
        #|name: two
      End
      When call run_core parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_DUPLICATE line 4:'
    End

    Context 'layout errors'
      Parameters
        'name:' 'E_SYNTAX line 1:'
        '- x\n -' 'E_SYNTAX line 2:'
        'a:\n    b: x' 'E_SYNTAX line 2:'
        'a: x\n- y' 'E_SYNTAX line 2:'
        '{}\na: x' 'E_SYNTAX line 2:'
        '  a: x' 'E_SYNTAX line 1:'
        'a:x' 'E_SYNTAX line 1:'
        '- name: value' 'E_SYNTAX line 1:'
        '---' 'E_SYNTAX line 1:'
        '# comment only' 'E_EMPTY line 1:'
      End
      It "rejects <$1>"
        Data printf '%b\n' "$1"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End

    It 'bounds nodes at 32 parent edges'
      deep() {
        i=0 pad=''
        while [ "$i" -lt "$1" ]; do
          printf '%sk:\n' "$pad"
          i=$((i + 1)) pad="$pad  "
        done
        printf '%sk: x\n' "$pad"
      }
      Data deep 31
      When call run_core validate
      The status should be success
      The stderr should be blank
    End

    It 'rejects the 33rd parent edge'
      deep() {
        i=0 pad=''
        while [ "$i" -lt "$1" ]; do
          printf '%sk:\n' "$pad"
          i=$((i + 1)) pad="$pad  "
        done
        printf '%sk: x\n' "$pad"
      }
      Data deep 32
      When call run_core validate
      The status should eq 1
      The stderr should start with 'E_DEPTH line 33:'
    End
  End

  Describe 'bytes'
    Context 'unsupported bytes'
      Parameters
        'a: x\tb\n' 'E_CHARACTER line 1:'
        'a: x\nb: y\r\n' 'E_CHARACTER line 2:'
        'a: x\nb: y' 'E_NEWLINE line 2:'
        '' 'E_EMPTY line 1:'
      End
      It "rejects <$1>"
        Data printf '%b' "$1"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End
  End

  Describe 'generate with the raw resolver'
    It 'writes every scalar verbatim in the canonical B layout'
      Data printf '%s\n' '0|map||' '1|scalar|name|YAMX' '1|scalar|odd|"\q"' '1|seq|items|' '2|scalar||-5' \
        '2|map||' '3|scalar|k|v:w' '2|seq||' '1|map|empty|' '1|scalar|$schema|http://x/#y'
      When call run_generate
      The status should be success
      The output should eq "$(printf '%s\n' 'name: YAMX' 'odd: "\q"' 'items:' '  - -5' '  -' '    k: v:w' '  - []' \
        'empty: {}' '$schema: http://x/#y')"
      The stderr should be blank
    End

    Context 'empty roots'
      Parameters
        '0|map||' '{}'
        '0|seq||' '[]'
      End
      It "writes the empty root <$2>"
        Data "$1"
        When call run_generate
        The status should be success
        The output should eq "$2"
      End
    End

    It 'is canonical: comments, blank lines and extra spaces are dropped, scalars and keys kept'
      roundtrip() {
        printf '# head\nname:   YAMX # comment\n\nitems:\n  -   "a b"   \n' | run_core parse > "$SHELLSPEC_TMPBASE/records" &&
          run_generate < "$SHELLSPEC_TMPBASE/records"
      }
      When call roundtrip
      The status should be success
      The output should eq "$(printf '%s\n' 'name: YAMX' 'items:' '  - "a b"')"
    End

    Context 'invalid scalars'
      # The core checks every written scalar, so raw cannot write YAML it would
      # not read back as the same scalar.
      Parameters
        'a: b'
        'a:'
        'a #b'
        ' x'
        'x '
        '-'
        '- x'
        "'x'"
        '"x'
        '"x"y'
        '[]'
        '{}'
        '&a'
        ''
      End
      It "rejects the scalar <$1> with its record line"
        Data printf '%s\n' '0|seq||' '1|scalar||ok' "1|scalar||$1"
        When call run_generate
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_SCALAR line 3:'
      End
    End

    It 'rejects a record kind that raw cannot write'
      Data printf '%s\n' '0|map||' '1|scalar|a|x' '1|str|b|x'
      When call run_generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_VALUE line 3:'
    End

    It 'rejects an invalid key with its record line'
      Data printf '%s\n' '0|map||' '1|map|a|' '2|scalar|Yes|x'
      When call run_generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_KEY line 3:'
    End
  End

  Describe 'YAM(M): a flat mapping of double-quoted scalars'
    It 'parses to the same untyped view and records as B'
      Data
        #|name: "yamx"
        #|$schema: "http://x/#y"
        #|empty: ""
      End
      When call run_core parse --profile M
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|name|"yamx"' '1|scalar|$schema|"http://x/#y"' '1|scalar|empty|""')"
      The stderr should be blank
    End

    Context 'malformed lines'
      Parameters
        'name: yamx' 'E_SYNTAX line 1:'
        'name: "a\\b"' 'E_SYNTAX line 1:'
        'name: "a\\"b"' 'E_SYNTAX line 1:'
        "name: 'yamx'" 'E_SYNTAX line 1:'
        'name: "x" # comment' 'E_SYNTAX line 1:'
        'name:  "x"' 'E_SYNTAX line 1:'
        'name: "x" ' 'E_SYNTAX line 1:'
        'a: "x"\n\nb: "y"' 'E_SYNTAX line 2:'
        'a: "x"\n# comment' 'E_SYNTAX line 2:'
        'a:\n  b: "x"' 'E_SYNTAX line 1:'
        'Yes: "x"' 'E_KEY line 1:'
        'a: "x"\na: "y"' 'E_DUPLICATE line 2:'
      End
      # Each case is a printf format: \\ is one backslash.
      It "rejects <$1>"
        Data printf '%b\n' "$1"
        When call run_core parse --profile M
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End

    It 'generates key: "value" lines'
      Data printf '%s\n' '0|map||' '1|scalar|name|"yamx"' '1|scalar|empty|""'
      When call run_generate --profile M
      The status should be success
      The output should eq "$(printf '%s\n' 'name: "yamx"' 'empty: ""')"
    End

    Context 'unwritable records'
      Parameters
        '1|scalar|a|yamx' 'E_SCALAR line 2:'
        '1|scalar|a|"a\"b"' 'E_SCALAR line 2:'
        '1|map|a|' 'E_SYNTAX line 2:'
      End
      It "rejects the record <$1>"
        Data printf '%s\n' '0|map||' "$1"
        When call run_generate --profile M
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End

    It 'rejects a root without entries'
      Data printf '%s\n' '0|map||'
      When call run_generate --profile M
      The status should eq 1
      The stderr should start with 'E_EMPTY line 1:'
    End
  End
End
