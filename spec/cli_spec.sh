Describe 'CLIs (#21)'
  # The three CLIs share flags, records, codes and exit statuses: 0 success,
  # 1 invalid data, 2 usage or I/O error. Each runs from YAMX_DIR, where its
  # library and add-on files sit beside it.
  Skip if 'YAM(B) examples' without_b

  Describe 'usage errors exit 2 with no output'
    Parameters
      'generate' 'generate requires --resolver'
      'json' 'json requires --resolver'
      '--resolver nope parse' 'unknown resolver: nope'
      '--profile X parse' 'unknown profile: X'
      '--sep a parse' 'unsupported separator'
      '--sep || parse' 'unsupported separator'
      'convert' 'usage:'
      '--resolver' 'usage:'
    End
    It "for <$1 FILE>"
      Data 'a: x'
      When call yamx_cli $1 "$SHELLSPEC_TMPBASE/cli-usage"
      The status should eq 2
      The output should be blank
      The stderr should include "$2"
    End

    It 'for an extra argument'
      When call yamx_cli parse a b
      The status should eq 2
      The output should be blank
      The stderr should start with 'usage:'
    End
  End

  Describe 'input and output'
    It 'reads standard input from -'
      read_stdin() { printf 'a: x\n' | yamx_cli parse -; }
      When call read_stdin
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|a|x')"
    End

    It 'reports a missing file as an I/O error'
      When call yamx_cli parse "$SHELLSPEC_TMPBASE/missing"
      The status should eq 2
      The output should be blank
      The stderr should eq 'E_IO: expected a readable regular file or -'
    End

    It 'reports a directory as an I/O error'
      When call yamx_cli parse "$SHELLSPEC_TMPBASE"
      The status should eq 2
      The stderr should start with 'E_IO:'
    End

    It 'reports a failed write as an I/O error'
      full() { printf 'a: x\n' | yamx_cli parse - > /dev/full; }
      Skip if 'no /dev/full' [ ! -w /dev/full ]
      When call full
      The status should eq 2
      The stderr should start with 'E_IO:'
    End

    It 'publishes nothing before a late failure'
      Data printf '%b' 'a: x\nb: y\nc: "x\n'
      When call cli_input parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SYNTAX line 3:'
    End

    It 'runs from any caller directory'
      elsewhere() (
        directory=$(cd "${YAMX_DIR:-src}" && pwd)
        cd "$SHELLSPEC_TMPBASE" && printf 'a: 1\n' > doc.yaml &&
          YAMX_DIR=$directory yamx_cli --resolver typed json doc.yaml
      )
      When call elsewhere
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "a": 1' '}')"
    End
  End

  Describe 'resolvers'
    It 'validate without a resolver checks structure only'
      Data 'a: yes'
      When call cli_input validate
      The status should be success
      The output should be blank
    End

    It 'validate with a resolver also resolves every scalar'
      Data printf '%b' 'a: x\nb: yes\n'
      When call cli_input validate --resolver typed
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SPELLING line 2:'
    End

    It 'validate --resolver raw is structure only'
      Data 'a: yes'
      When call cli_input validate --resolver raw
      The status should be success
    End

    It 'json exports raw scalars as strings'
      Data 'a: 1'
      When call cli_input json --resolver raw
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "a": "1"' '}')"
    End

    It 'raw generate reads only scalar records'
      Data printf '%b' '0|map||\n1|str|a|x\n'
      When call cli_input generate --resolver raw
      The status should eq 1
      The stderr should start with 'E_VALUE line 2:'
    End

    Describe 'a user resolver file in each language'
      # Versions stay strings; every other scalar is read as typed reads it.
      resolver_path() {
        case ${YAMX_IMPL:-shell} in
          js) cat > "$SHELLSPEC_TMPBASE/versions.mjs" <<'RESOLVER'
export function fromScalar(s) { return /^[0-9]+\.[0-9]+$/.test(s) ? s : s === 'yes' ? 'YES' : s; }
export function toScalar(value) { return typeof value === 'string' ? value : String(value); }
RESOLVER
            echo "$SHELLSPEC_TMPBASE/versions.mjs" ;;
          lua) cat > "$SHELLSPEC_TMPBASE/versions.lua" <<'RESOLVER'
return {
  from_scalar = function(s) if s == 'yes' then return 'YES' end return s end,
  to_scalar = function(value) return tostring(value) end,
}
RESOLVER
            echo "$SHELLSPEC_TMPBASE/versions.lua" ;;
          *) cat > "$SHELLSPEC_TMPBASE/versions.sh" <<'RESOLVER'
from_scalar() {
  yamx_kind=str
  case $1 in yes) yamx_value=YES ;; *) yamx_value=$1 ;; esac
}
to_scalar() { yamx_value=$2; }
RESOLVER
            echo "$SHELLSPEC_TMPBASE/versions.sh" ;;
        esac
      }

      It 'parses with it, printing str records'
        Data printf '%b' 'v: 1.0\nok: yes\n'
        When call cli_input parse --resolver "$(resolver_path)"
        The status should be success
        The output should eq "$(printf '%s\n' '0|map||' '1|str|v|1.0' '1|str|ok|YES')"
      End

      It 'generates with it'
        Data printf '%b' '0|map||\n1|str|v|1.0\n'
        When call cli_input generate --resolver "$(resolver_path)"
        The status should be success
        The output should eq 'v: 1.0'
      End

      It 'reports a failing resolver with exit 2 and no output'
        broken_path() {
          case ${YAMX_IMPL:-shell} in
            js) printf 'export function fromScalar() { throw new Error("boom"); }\nexport function toScalar(v) { return v; }\n' \
              > "$SHELLSPEC_TMPBASE/broken.mjs" && echo "$SHELLSPEC_TMPBASE/broken.mjs" ;;
            lua) printf 'return { from_scalar = function() error("boom") end, to_scalar = tostring }\n' \
              > "$SHELLSPEC_TMPBASE/broken.lua" && echo "$SHELLSPEC_TMPBASE/broken.lua" ;;
            *) printf 'from_scalar() {\n' > "$SHELLSPEC_TMPBASE/broken.sh" && echo "$SHELLSPEC_TMPBASE/broken.sh" ;;
          esac
        }
        Data 'a: x'
        When call cli_input parse --resolver "$(broken_path)"
        The status should eq 2
        The output should be blank
        The stderr should include 'E_IO'
      End

      It 'reports a missing resolver file as an I/O error'
        Data 'a: x'
        When call cli_input parse --resolver ./missing-resolver
        The status should eq 2
        The output should be blank
        The stderr should start with 'E_IO:'
      End
    End
  End

  Describe 'separators'
    It 'keeps any separator inside the last field, and reads it back'
      roundtrip() {
        printf 'a: "x;y"\n' | yamx_cli --resolver typed --sep ';' parse - > "$SHELLSPEC_TMPBASE/sep-records" &&
          cat "$SHELLSPEC_TMPBASE/sep-records" &&
          yamx_cli --resolver typed --sep ';' generate "$SHELLSPEC_TMPBASE/sep-records"
      }
      When call roundtrip
      The status should be success
      The output should eq "$(printf '%s\n' '0;map;;' '1;str;a;x;y' 'a: x;y')"
    End

    It 'accepts TAB, and TAB-separated records for generate'
      tab_roundtrip() {
        tab=$(printf '\t')
        printf 'items:\n  - x\n' | yamx_cli --sep "$tab" parse - > "$SHELLSPEC_TMPBASE/tab-records" &&
          yamx_cli --sep "$tab" --resolver raw generate "$SHELLSPEC_TMPBASE/tab-records"
      }
      When call tab_roundtrip
      The status should be success
      The output should eq "$(printf '%s\n' 'items:' '  - x')"
    End

    Context 'TAB and CR in records (#22)'
      # Records carry them for typed strings; a raw scalar or a key holding
      # one is left to the scalar and key checks.
      Parameters
        '1|scalar|a|x\ty' 'E_SCALAR line 2:'
        '1|scalar|a|x\ry' 'E_SCALAR line 2:'
        '1|scalar|a\tb|"x"' 'E_KEY line 2:'
      End
      It "rejects <$1> with $2"
        Data printf '%b' '0|map||\n' "$1\\n"
        When call cli_input generate --resolver raw
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End
  End

  Describe 'record terminators and E_RECORD (#22)'
    # Records end with LF by default. --rs picks another C0 control byte, such
    # as \036 (RS), so that a value can hold LF; no value can hold the byte
    # itself. E_RECORD is a transport limit, named with the option to change.
    rs_byte() { printf '\036'; }
    Context 'refused terminators'
      Parameters
        'x' 'a printable character'
        ';;' 'two characters'
        '\t' 'TAB, which a value can hold'
        '\r' 'CR, which a value can hold'
        '\036\036' 'two control bytes'
        '\177' 'DEL, which is not a C0 control'
        '\303\251' 'a multi-byte character'
      End
      It "refuses $2 as a usage error"
        Data 'a: x'
        When call cli_input parse --rs "$(printf '%b' "$1")"
        The status should eq 2
        The output should be blank
        The stderr should include 'unsupported record terminator'
      End
    End

    It 'refuses an empty terminator as a usage error'
      Data 'a: x'
      When call cli_input parse --rs ''
      The status should eq 2
      The output should be blank
      The stderr should include 'unsupported record terminator'
    End

    It 'accepts LF, the default, explicitly'
      lf_parse() { lf=$(printf '\nx') && printf 'a: x\n' | yamx_cli --rs "${lf%x}" parse -; }
      When call lf_parse
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|a|x')"
    End

    It 'writes typed values holding LF, TAB and CR under --rs, and reads them back'
      rs_roundtrip() {
        printf '%s\n' 'v: "a\nb\tc\rd"' 'w: x' | yamx_cli --resolver typed --rs "$(rs_byte)" parse - > "$SHELLSPEC_TMPBASE/rs-records" &&
          tr '\036\n\t\r' '~^>%' < "$SHELLSPEC_TMPBASE/rs-records" && echo &&
          yamx_cli --resolver typed --rs "$(rs_byte)" generate "$SHELLSPEC_TMPBASE/rs-records"
      }
      When call rs_roundtrip
      The status should be success
      # The records shown with RS as ~, LF as ^, TAB as > and CR as %.
      The output should eq "$(printf '%s\n' '0|map||~1|str|v|a^b>c%d~1|str|w|x~' 'v: "a\nb\tc\rd"' 'w: x')"
    End

    It 'counts record lines by the terminator, and requires a final one'
      Data printf '%b' '0|map||\0036' '1|str|v|a\nb\0036' '1|int|n|x\0036'
      When call cli_input generate --resolver typed --rs "$(rs_byte)"
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_VALUE line 3:'
    End

    It 'rejects records without a final terminator with E_NEWLINE'
      Data printf '%b' '0|map||\0036' '1|str|v|x'
      When call cli_input generate --resolver typed --rs "$(rs_byte)"
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_NEWLINE line 2:'
    End

    It 'leaves a raw scalar holding LF to the scalar check'
      Data printf '%b' '0|map||\0036' '1|scalar|v|a\nb\0036'
      When call cli_input generate --resolver raw --rs "$(rs_byte)"
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SCALAR line 2:'
    End

    It 'rejects a quoted key holding the --sep byte with E_RECORD on its input line'
      Data
        #|ok: 1
        #|"a;b": x
        #|"a|b":
        #|  c: y
      End
      When call cli_input parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_RECORD line 3:'
    End

    It 'finds the input line of such a key in a sequence of mappings, past comments and blank lines'
      # Each node after the root comes from one content line; the JS and Lua
      # CLIs find the line from the node's preorder number.
      Data
        #|items:
        #|  -
        #|    # a comment
        #|
        #|    ok: 1
        #|  -
        #|    "a|b": 2
      End
      When call cli_input parse
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_RECORD line 7:'
    End

    It 'writes the same key under another --sep'
      Data
        #|"a|b":
        #|  c: y
      End
      When call cli_input parse --sep ';'
      The status should be success
      The output should eq "$(printf '%s\n' '0;map;;' '1;map;a|b;' '2;scalar;c;y')"
    End

    It 'exports any key and a string holding LF as JSON, which needs no records'
      Data
        #|"a|b": "x\ny"
      End
      When call cli_input json --resolver typed
      The status should be success
      The output should eq "$(printf '%s\n' '{' '  "a|b": "x\ny"' '}')"
    End
  End

  Describe 'transport records'
    # The same record checks as the shell library, in every CLI.
    Context 'malformed records'
      Parameters
        '0|map||\n1|scalar|a' 'E_SYNTAX line 2:'
        '0|map||\nx|scalar|a|v' 'E_SYNTAX line 2:'
        '0|map||\n01|scalar|a|v' 'E_SYNTAX line 2:'
        '0|map||\n2|scalar|a|v' 'E_SYNTAX line 2:'
        '0|map||\n0|map||' 'E_SYNTAX line 2:'
        '0|scalar||x' 'E_SYNTAX line 1:'
        '1|map||' 'E_SYNTAX line 1:'
        '0|map|k|' 'E_SYNTAX line 1:'
        '0|map||x' 'E_SYNTAX line 1:'
        '0|map||\n1||a|v' 'E_SYNTAX line 2:'
        '0|map||\n1|scalar|a|x\n2|scalar|b|y' 'E_SYNTAX line 3:'
        '0|seq||\n1|scalar|a|x' 'E_KEY line 2:'
        '0|map||\n1|scalar||x' 'E_KEY line 2:'
        '0|map||\n33|map||' 'E_DEPTH line 2:'
        '0|map||\n1|scalar|a|x\n1|map|b|\n2|scalar|a|x\n1|scalar|a|y' 'E_DUPLICATE line 5:'
      End
      It "rejects <$1>"
        Data printf '%b\n' "$1"
        When call cli_input generate --resolver raw
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End

    It 'rejects the 33rd parent edge of a record chain'
      chain() {
        i=0
        while [ "$i" -le 33 ]; do
          printf '%s|seq||\n' "$i"
          i=$((i + 1))
        done
      }
      Data chain
      When call cli_input generate --resolver raw
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_DEPTH line 34:'
    End
  End
End
