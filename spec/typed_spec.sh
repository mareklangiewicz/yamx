Describe 'Typed resolver (#25)'
  # Typed reads only spellings that common YAML 1.1 and 1.2 readers all read
  # the same way (#18), and rejects every other spelling loudly. Records carry
  # the kinds str, int, bool and null; a str value is the exact decoded string.
  # Through the CLI under test (spec/spec_helper.sh), with --resolver typed.
  typed() {
    operation=$1
    shift
    cli_input "$operation" --resolver typed "$@"
  }

  Describe 'reading'
    Skip if 'YAM(B) examples' without_b
    It 'reads plain words as strings'
      Data
        #|name: YAMX
      End
      When call typed parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|str|name|YAMX')"
      The stderr should be blank
    End

    It 'reads exactly lowercase null, true and false, and safe decimal integers'
      Data
        #|none: null
        #|yes_: true
        #|no_: false
        #|zero: 0
        #|count: 42
        #|below: -7
        #|max: 9007199254740991
        #|min: -9007199254740991
      End
      When call typed parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|null|none|' '1|bool|yes_|true' '1|bool|no_|false' \
        '1|int|zero|0' '1|int|count|42' '1|int|below|-7' '1|int|max|9007199254740991' '1|int|min|-9007199254740991')"
      The stderr should be blank
    End

    It 'reads double-quoted scalars as strings, decoding only \" and \\'
      Data
        #|word: "true"
        #|number: "123"
        #|norway: "NO"
        #|home: "$HOME"
        #|empty: ""
        #|quote: "say \"hi\""
        #|path: "C:\\tools\\"
        #|pipe: "a|b # not a comment"
      End
      When call typed parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|str|word|true' '1|str|number|123' '1|str|norway|NO' \
        '1|str|home|$HOME' '1|str|empty|' '1|str|quote|say "hi"' '1|str|path|C:\tools\' '1|str|pipe|a|b # not a comment')"
      The stderr should be blank
    End

    It 'decodes \t and \r to TAB and CR, keeps UTF-8 and reads an escaped backslash before n as text (#22)'
      # The document holds the escapes as text; only the UTF-8 is raw bytes.
      utf8_doc() {
        printf '%s\n' 'tab: "a\tb"' 'cr: "a\rb"' "cafe: \"caf$(printf '\303\251') \\\"ok\\\"\"" 'text: "C:\\new\\table"' |
          typed parse
      }
      When call utf8_doc
      The status should be success
      The output should eq "$(printf '%b' '0|map||\n1|str|tab|a\tb\n1|str|cr|a\rb\n1|str|cafe|caf\0303\0251 "ok"\n' \
        '1|str|text|C:\\new\\table')"
      The stderr should be blank
    End

    It 'validates \n, which only a record cannot hold under the LF terminator (#22)'
      Data
        #|ok: 1
        #|text: "a\nb"
      End
      When call typed validate
      The status should be success
      The output should be blank
    End

    It 'refuses to write a record whose value holds an LF, with E_RECORD on its input line'
      Data
        #|ok: 1
        #|text: "a\nb"
      End
      When call typed parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_RECORD line 2:'
    End
  End

  Context 'escapes other than \" \\ \n \t and \r'
    Skip if 'YAM(B) examples' without_b
    # The other YAML escapes wait for a real need (#22): \N, \L and \P would
    # write refused characters, and the control escapes cannot travel through
    # sh and awk.
    Parameters
      '\N'
      '\L'
      '\P'
      '\0'
      '\a'
      '\b'
      '\e'
      '\v'
      '\f'
      '\_'
      '\/'
      '\u0041'
      '\x41'
      '\U00000041'
      '\q'
      '\ '
    End
    It "rejects <$1> with E_ESCAPE on its line"
      Data printf 'ok: 1\nv: "a%sb"\n' "$1"
      When call typed parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_ESCAPE line 2:'
    End
  End

  Describe 'rejected plain spellings'
    Skip if 'YAM(B) examples' without_b
    Context 'integers beyond the safe range, and -0'
      # The range is checked on the digits, before any conversion can round.
      Parameters
        '9007199254740992'
        '-9007199254740992'
        '9007199254740993'
        '12345678901234567890'
        '-0'
      End
      It "rejects <$1> with E_RANGE on its line"
        Data printf 'ok: 1\nv: %s\n' "$1"
        When call typed parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_RANGE line 2:'
      End
    End

    Context 'spellings that YAML readers disagree on, or that are not strings'
      # Norway words are 1.1 booleans in any case; other case forms of null,
      # true and false, floats, other integer forms and non-word starts are
      # read differently by 1.1 and 1.2 readers, or are not strings at all.
      Parameters
        'yes'
        'No'
        'NO'
        'on'
        'OFF'
        'y'
        'N'
        'True'
        'FALSE'
        'Null'
        'NULL'
        '~'
        '007'
        '+1'
        '0x1F'
        '0o7'
        '1_000'
        '9.3'
        '1e3'
        '.inf'
        '-.inf'
        '.nan'
        '12:30'
        '-5x'
        '$HOME'
        '.hidden'
        '-dash'
      End
      It "rejects <$1> with E_SPELLING on its line"
        Data printf 'ok: 1\nv: %s\n' "$1"
        When call typed parse
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_SPELLING line 2:'
      End
    End
  End

  Describe 'writing'
    Skip if 'YAM(B) examples' without_b
    It 'writes a string plain exactly when it reads back the same, and quotes it otherwise'
      Data
        #|0|map||
        #|1|str|name|YAMX
        #|1|str|path|/usr/local
        #|1|str|answer|no
        #|1|str|word|true
        #|1|str|number|123
        #|1|str|colon|a: b
        #|1|str|home|$HOME
        #|1|str|empty|
        #|1|str|inner|say "hi"
        #|1|str|tools|C:\tools\
        #|1|str|pipe|a|b
        #|1|str|quote|"hi" there
        #|1|str|slash|\\server\
        #|1|str|both|- \"x\"
      End
      When call typed generate
      The status should be success
      The output should eq "$(printf '%s\n' 'name: YAMX' 'path: /usr/local' 'answer: "no"' 'word: "true"' \
        'number: "123"' 'colon: "a: b"' 'home: "$HOME"' 'empty: ""' 'inner: say "hi"' \
        'tools: C:\tools\' 'pipe: a|b' 'quote: "\"hi\" there"' 'slash: "\\\\server\\"' \
        'both: "- \\\"x\\\""')"
      The stderr should be blank
    End

    It 'quotes TAB, CR and UTF-8 strings, with raw UTF-8 and only the five escapes (#22)'
      Data printf '%b' '0|map||\n' '1|str|tab|a\tb\n' '1|str|cr|a\rb\n' '1|str|cafe|caf\0303\0251\n' \
        '1|str|text|"x" C:\\new\n'
      When call typed generate
      The status should be success
      The output should eq "$(printf '%b' 'tab: "a\\tb"\n' 'cr: "a\\rb"\n' 'cafe: "caf\0303\0251"\n' \
        'text: "\\"x\\" C:\\\\new"')"
      The stderr should be blank
    End

    It 'writes integers, booleans and null plain, in nested collections'
      Data
        #|0|map||
        #|1|int|count|42
        #|1|int|below|-9007199254740991
        #|1|bool|on_|true
        #|1|seq|items|
        #|2|bool||false
        #|2|null||
        #|2|map||
        #|3|int|zero|0
      End
      When call typed generate
      The status should be success
      The output should eq "$(printf '%s\n' 'count: 42' 'below: -9007199254740991' 'on_: true' 'items:' \
        '  - false' '  - null' '  -' '    zero: 0')"
      The stderr should be blank
    End

    It 'writes an int record holding -0 as 0, as the native writers write a native -0'
      # Writers judge a number by its value (#29); only the reader rejects
      # the plain spelling -0, because YAML readers disagree on it.
      Data printf '%b' '0|map||\n1|int|zero|-0\n'
      When call typed generate
      The status should be success
      The output should eq 'zero: 0'
      The stderr should be blank
    End

    It 'rejects an integer beyond the safe range with E_RANGE on its record line'
      Data printf '%b' '0|map||\n1|int|ok|1\n1|int|big|9007199254740992\n'
      When call typed generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_RANGE line 3:'
    End

    It 'rejects a record kind it does not write with E_VALUE'
      Data printf '%b' '0|map||\n1|str|ok|x\n1|scalar|v|x\n'
      When call typed generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_VALUE line 3:'
    End
  End

  Describe 'typed records'
    # Every CLI reads records with the same checks as the shell library.
    Skip if 'YAM(B) examples' without_b

    Context 'malformed record values'
      Parameters
        'int' '007' 'E_VALUE'
        'int' '+1' 'E_VALUE'
        'int' '1.0' 'E_VALUE'
        'int' '' 'E_VALUE'
        'bool' 'yes' 'E_VALUE'
        'bool' 'True' 'E_VALUE'
        'null' 'x' 'E_VALUE'
      End
      It "rejects a $1 record holding <$2> with $3"
        Data printf '0|map||\n1|str|ok|x\n1|%s|v|%s\n' "$1" "$2"
        When call typed generate
        The status should eq 1
        The output should be blank
        The stderr should start with "$3 line 3:"
      End
    End

    Context 'strings holding a character the core refuses (#22)'
      # Records carry any well-formed character; whether a string may hold it
      # is the typed writer's call, so it is E_STRING on the record's line.
      Parameters
        'NEL' '\0302\0205'
        'a C1 control' '\0302\0233'
        'U+2028' '\0342\0200\0250'
        'a BOM' '\0357\0273\0277'
        'U+FFFE' '\0357\0277\0276'
      End
      It "rejects a str record holding $1 with E_STRING"
        Data printf '%b' '0|map||\n1|str|ok|x\n' "1|str|v|a$2\n"
        When call typed generate
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_STRING line 3:'
      End
    End

    It 'writes a str record holding U+00A0, the first character the core accepts, double-quoted (#22)'
      Data printf '%b' '0|map||\n1|str|v|a\0302\0240\n'
      When call typed generate
      The status should be success
      The output should eq "$(printf '%b' 'v: "a\0302\0240"')"
    End

    Context 'records no field can hold (#22)'
      # Malformed UTF-8 and controls other than LF, TAB and CR are not text at
      # all, so the record input check rejects them before any field check.
      Parameters
        'an encoded surrogate' '\0355\0240\0200'
        'ESC' '\033'
      End
      It "rejects a str record holding $1 with E_CHARACTER"
        Data printf '%b' '0|map||\n1|str|ok|x\n' "1|str|v|a$2\n"
        When call typed generate
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_CHARACTER line 3:'
      End
    End

    It 'rejects a str record holding a truncated sequence with E_CHARACTER'
      Skip if 'zsh checks UTF-8 structure only partly (ADR 0001)' zsh_utf8_gap
      Data printf '%b' '0|map||\n1|str|ok|x\n' '1|str|v|a\0303\n'
      When call typed generate
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_CHARACTER line 3:'
    End

    It 'keeps a TAB inside the last field of TAB-separated records, and writes it as \t (#22)'
      tab_string() {
        printf '0\tmap\t\t\n1\tstr\tv\ta\tb\n' | typed generate --sep "$(printf '\t')"
      }
      When call tab_string
      The status should be success
      The output should eq 'v: "a\tb"'
    End

    It 'writes every TAB of a run, and TABs at either end, as \t'
      # The shell splits on TAB as IFS white space, whose runs collapse, so
      # runs and edge TABs take another route there.
      Data printf '0|map||\n1|str|v|\t\ta\t\t\tb\t\n'
      When call typed generate
      The status should be success
      The output should eq 'v: "\t\ta\t\t\tb\t"'
    End

    It 'reads and writes with any separator, keeping it inside a string'
      roundtrip() {
        printf 'a: "x;y"\n' | typed parse --sep ';' > "$SHELLSPEC_TMPBASE/typed-records" &&
          cat "$SHELLSPEC_TMPBASE/typed-records" &&
          typed generate --sep ';' < "$SHELLSPEC_TMPBASE/typed-records"
      }
      When call roundtrip
      The status should be success
      The output should eq "$(printf '%s\n' '0;map;;' '1;str;a;x;y' 'a: x;y')"
    End
  End

  Describe 'YAM(M) values are always quoted'
    Skip if 'YAM(M) examples' without_m

    It 'reads YAM(M) values, which are always quoted, as strings'
      Data
        #|name: "yamx"
        #|empty: ""
      End
      When call typed parse --profile M
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|str|name|yamx' '1|str|empty|')"
      The stderr should be blank
    End

    It 'quotes every YAM(M) string, since M values are always quoted'
      Data
        #|0|map||
        #|1|str|name|yamx
        #|1|str|empty|
      End
      When call typed generate --profile M
      The status should be success
      The output should eq "$(printf '%s\n' 'name: "yamx"' 'empty: ""')"
      The stderr should be blank
    End

    It 'leaves YAM(M) values the core cannot write to E_SCALAR'
      # M values cannot hold a quote or a backslash, and are never plain.
      Data printf '%b' '0|map||\n1|str|ok|x\n1|int|v|1\n'
      When call typed generate --profile M
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SCALAR line 3:'
    End
  End
End
