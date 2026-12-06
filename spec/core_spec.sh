Describe 'Core parser and raw resolver (#24)'
  # Through the CLI under test (spec/spec_helper.sh), with the raw resolver.
  run_core() { cli_input "$@"; }
  run_generate() { cli_input generate --resolver raw "$@"; }

  Describe 'scalars are exact source text'
    Skip if 'YAM(B) examples' without_b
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
    Skip if 'YAM(B) examples' without_b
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

  Describe 'keys are double-quoted text without escapes (#22)'
    Skip if 'YAM(B) examples' without_b
    # The key is the text between the quotes: printable ASCII except " and \.
    It 'reads a quoted key as its bare text, so plain-rule misfits and indicator text become keys'
      Data
        #|"123": a
        #|"0x808": b
        #|"notepad++": c
        #|"true": d
        #|"a: b # c": e
        #|" spaced ": f
        #|"-": g
        #|"x": "y" # comment
        #|"list":
        #|  - h
      End
      When call run_core parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|123|a' '1|scalar|0x808|b' '1|scalar|notepad++|c' \
        '1|scalar|true|d' '1|scalar|a: b # c|e' '1|scalar| spaced |f' '1|scalar|-|g' '1|scalar|x|"y"' \
        '1|seq|list|' '2|scalar||h')"
      The stderr should be blank
    End

    It 'treats a quoted key and the same plain key as duplicates, since both are the same text'
      Data
        #|a: x
        #|"a": y
      End
      When call run_core parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_DUPLICATE line 2:'
    End

    Context 'malformed quoted keys'
      Parameters
        '"": x'
        '"a\"b": x'
        '"a\\b": x'
        '"a"b: x'
        '"a" : x'
        '"a: x'
        '"a"x: y'
      End
      It "rejects the key in <$1>"
        Data printf '%s\n' "$1"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_KEY line 1:'
      End
    End
  End

  Describe 'keys are plain, fixed by the core'
    Skip if 'YAM(B) examples' without_b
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

    Context 'excluded and malformed plain keys'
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
    Skip if 'YAM(B) examples' without_b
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

    Context 'duplicates among many similar keys'
      # item_100 to item_150 share a length and a first character. The shell
      # core moves keys past the 32nd of such a crowd to finer buckets, so a
      # repeat can sit in either kind.
      items() {
        i=100
        while [ "$i" -le 150 ]; do
          printf 'item_%s: x\n' "$i"
          i=$((i + 1))
        done
        printf 'item_%s: again\n' "$1"
      }
      Parameters
        110 'early in the crowd'
        140 'late in the crowd'
      End
      It "finds a repeated key $2"
        Data items "$1"
        When call run_core validate
        The status should eq 1
        The stderr should start with 'E_DUPLICATE line 52:'
      End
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

  Describe 'size caps'
    # Lines are at most 1,024 bytes (YAML's own key limit), and records at
    # most 2,048. Within the caps the shell core may use plain parameter
    # expansions whose cost grows with the square of the length.
    long() { printf '%s\n' 'a: "x"'; printf 'k: "%s"\n' "$(printf "%$1s" '' | tr ' ' x)"; }
    It 'accepts a 1,024-byte line'
      Data long 1019
      When call run_core validate
      The status should be success
      The stderr should be blank
    End
    It 'rejects a 1,025-byte line'
      Data long 1020
      When call run_core validate
      The status should eq 1
      The stderr should start with 'E_LENGTH line 2:'
    End
    record() { printf '0|map||\n1|scalar|k|"%s"\n' "$(printf "%$1s" '' | tr ' ' x)"; }
    It 'generates a 1,024-byte line'
      Data record 1019
      When call run_generate
      The status should be success
      The output should end with 'x"'
    End
    It 'refuses to generate a 1,025-byte line'
      Data record 1020
      When call run_generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_LENGTH line 2:'
    End
    It 'rejects a record over 2,048 bytes'
      Data record 2100
      When call run_generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_LENGTH line 2:'
    End
  End

  Describe 'bytes'
    Skip if 'YAM(B) examples' without_b
    Context 'unsupported bytes'
      # Printable ASCII and LF, plus UTF-8 inside double quotes: no TAB, CR,
      # NUL or DEL anywhere.
      Parameters
        'a: x\tb\n' 'E_CHARACTER line 1:'
        'a: x\nb: y\r\n' 'E_CHARACTER line 2:'
        'a: x\0177\n' 'E_CHARACTER line 1:'
        'a: "x\0177"\n' 'E_CHARACTER line 1:'
        'a: x\nb: "y\tz"\n' 'E_CHARACTER line 2:'
        'a: x\nb: "y\rz"\n' 'E_CHARACTER line 2:'
        'a: x\nb: "y\0033z"\n' 'E_CHARACTER line 2:'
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

    Context 'NUL bytes'
      # The shell implementation's one documented precondition (ADR 0001):
      # dash, Bash and ash read silently drop NUL, so no pure shell sees it.
      Skip if 'no pure shell can see NUL (ADR 0001)' is_shell
      Parameters
        'a: x\nb: y\0z\n'
        'a: x\nb: "y\0z"\n'
      End
      It "rejects <$1>"
        Data printf '%b' "$1"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_CHARACTER line 2:'
      End
    End
  End

  Describe 'UTF-8 inside double-quoted scalars (#22)'
    Skip if 'YAM(B) examples' without_b
    # Code points from U+00A0 that YAML 1.1 and 1.2 both read as one ordinary
    # character: no C1 controls, no U+2028/U+2029 (1.1 line breaks), no
    # U+FEFF, U+FFFE, U+FFFF or surrogates. The scalar stays its source bytes.
    # b holds U+00A0, U+D7FF, U+E000 and U+FFFD: the edges of the accepted
    # ranges. The item holds an emoji and U+10FFFF, the last code point.
    It 'reads UTF-8 in mapping values and sequence items as the exact source bytes'
      Data printf '%b' 'a: "caf\0303\0251"\n' 'b: "\0302\0240|\0355\0237\0277|\0356\0200\0200|\0357\0277\0275"\n' \
        'c:\n' '  - "\0360\0237\0230\0200\0364\0217\0277\0277" # emoji, U+10FFFF\n'
      When call run_core parse
      The status should be success
      The output should eq "$(printf '%b' '0|map||\n' '1|scalar|a|"caf\0303\0251"\n' \
        '1|scalar|b|"\0302\0240|\0355\0237\0277|\0356\0200\0200|\0357\0277\0275"\n' '1|seq|c|\n' \
        '2|scalar||"\0360\0237\0230\0200\0364\0217\0277\0277"')"
      The stderr should be blank
    End

    Context 'refused characters and malformed UTF-8'
      Parameters
        '\0302\0200' 'U+0080, a C1 control'
        '\0302\0205' 'U+0085 NEL, a YAML 1.1 line break'
        '\0302\0237' 'U+009F, the last C1 control'
        '\0342\0200\0250' 'U+2028, a YAML 1.1 line break'
        '\0342\0200\0251' 'U+2029, a YAML 1.1 line break'
        '\0357\0273\0277' 'U+FEFF, a byte order mark'
        '\0357\0277\0276' 'U+FFFE, a noncharacter'
        '\0357\0277\0277' 'U+FFFF, a noncharacter'
        '\0355\0240\0200' 'U+D800, a surrogate'
        '\0355\0277\0277' 'U+DFFF, a surrogate'
        '\0300\0200' 'an overlong 2-byte NUL'
        '\0301\0277' 'an overlong 2-byte DEL'
        '\0340\0237\0277' 'an overlong 3-byte form'
        '\0360\0217\0277\0277' 'an overlong 4-byte form'
        '\0364\0220\0200\0200' 'a code point above U+10FFFF'
        '\0365\0200\0200\0200' 'a lead byte beyond F4'
        '\0377' 'the byte FF'
      End
      It "rejects $2 on its line"
        Data printf '%b' 'a: "ok"\n' "b: \"x$1y\"\n"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_CHARACTER line 2:'
      End
    End

    Context 'malformed UTF-8 structure'
      Skip if 'zsh checks UTF-8 structure only partly (ADR 0001)' zsh_utf8_gap
      Parameters
        '\0200' 'a lone continuation byte'
        '\0303' 'a truncated 2-byte sequence'
        '\0342\0202' 'a truncated 3-byte sequence'
        '\0360\0237\0230' 'a truncated 4-byte sequence'
        '\0303\0251\0251' 'a stray continuation after a character'
      End
      It "rejects $2 on its line"
        Data printf '%b' 'a: "ok"\n' "b: \"x$1y\"\n"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_CHARACTER line 2:'
      End
    End

    It 'rejects a byte order mark at the start of the document'
      Data printf '%b' '\0357\0273\0277a: "x"\n'
      When call run_core parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_CHARACTER line 1:'
    End

    Context 'UTF-8 outside double-quoted scalars'
      # Keys, plain scalars, comments and indentation stay printable ASCII.
      Parameters
        'k: x' 'caf\0303\0251: "x"' 'a plain key'
        'k: x' '"caf\0303\0251": "x"' 'a quoted key'
        'k: x' 'a: caf\0303\0251' 'a plain scalar'
        '- x' '- caf\0303\0251' 'a plain sequence item'
        'k: x' '# caf\0303\0251' 'a comment line'
        'k: x' 'a: "x" # caf\0303\0251' 'a comment after a quoted scalar'
        'k: x' 'a: x # caf\0303\0251' 'a comment after a plain scalar'
        '- x' '- "x" # caf\0303\0251' 'a comment after a quoted item'
        'k: x' 'a: {} # caf\0303\0251' 'a comment after an empty collection'
      End
      It "rejects $3 on its line"
        Data printf '%b' "$1\\n" "$2\\n"
        When call run_core parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_CHARACTER line 2:'
      End
    End

    It 'rejects UTF-8 in the comment of a key that opens a child collection'
      Data printf '%b' 'a: # caf\0303\0251\n' '  b: x\n'
      When call run_core parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_CHARACTER line 1:'
    End
  End

  Describe 'generate with the raw resolver'
    Skip if 'YAM(B) examples' without_b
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

    It 'writes a key bare when the plain rule admits it, and double-quoted otherwise (#22)'
      Data printf '%s\n' '0|map||' '1|scalar|name|a' '1|scalar|Yes|b' '1|scalar|123|c' '1|map|a: b # c|' \
        '2|scalar| x |d'
      When call run_generate
      The status should be success
      The output should eq "$(printf '%s\n' 'name: a' '"Yes": b' '"123": c' '"a: b # c":' '  " x ": d')"
      The stderr should be blank
    End

    It 'writes UTF-8 only inside double-quoted scalars (#22)'
      Data printf '%b' '0|seq||\n' '1|scalar||"caf\0303\0251"\n'
      When call run_generate
      The status should be success
      The output should eq "$(printf '%b' '- "caf\0303\0251"')"
      The stderr should be blank
    End

    Context 'UTF-8 records it cannot write'
      # Records carry any well-formed character; the scalar and key checks then
      # keep UTF-8 inside double quotes and refuse what the core does.
      Parameters
        '1|scalar|a|caf\0303\0251' 'E_SCALAR line 2:'
        '1|scalar|caf\0303\0251|"x"' 'E_KEY line 2:'
        '1|scalar|a|"\0302\0205"' 'E_SCALAR line 2:'
      End
      It "rejects the record <$1>"
        Data printf '%b' '0|map||\n' "$1\\n"
        When call run_generate
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End

    It 'rejects a record holding a truncated sequence with E_CHARACTER'
      Skip if 'zsh checks UTF-8 structure only partly (ADR 0001)' zsh_utf8_gap
      Data printf '%b' '0|map||\n' '1|scalar|a|"\0303"\n'
      When call run_generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_CHARACTER line 2:'
    End

    Context 'unwritable keys'
      # A quoted key has no escapes, so " and \ have no spelling at all.
      Parameters
        'a"b'
        'a\b'
      End
      It "rejects the key <$1> with its record line"
        Data printf '%s\n' '0|map||' '1|map|a|' "2|scalar|$1|x"
        When call run_generate
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_KEY line 3:'
      End
    End
  End

  Describe 'YAM(M): a flat mapping of double-quoted scalars'
    Skip if 'YAM(M) examples' without_m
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

    It 'keeps printable ASCII only: no UTF-8 even inside double quotes (#22)'
      Data printf '%b' 'a: "caf\0303\0251"\n'
      When call run_core parse --profile M
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_CHARACTER line 1:'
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
        '1|scalar|Yes|"x"' 'E_KEY line 2:'
        '1|scalar|123|"x"' 'E_KEY line 2:'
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
