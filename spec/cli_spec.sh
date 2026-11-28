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
      Data printf 'a: x\nb: y\nc: "x\n'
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
      Data printf 'a: x\nb: yes\n'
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
      Data printf '0|map||\n1|str|a|x\n'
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
          *) cat > "$SHELLSPEC_TMPBASE/versions.awk" <<'RESOLVER'
function from_scalar(s) { yamx_kind = "str"; return s == "yes" ? "YES" : s }
function to_scalar(kind, value) { return value }
RESOLVER
            echo "$SHELLSPEC_TMPBASE/versions.awk" ;;
        esac
      }

      It 'parses with it, printing str records'
        Data printf 'v: 1.0\nok: yes\n'
        When call cli_input parse --resolver "$(resolver_path)"
        The status should be success
        The output should eq "$(printf '%s\n' '0|map||' '1|str|v|1.0' '1|str|ok|YES')"
      End

      It 'generates with it'
        Data printf '0|map||\n1|str|v|1.0\n'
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
            *) printf 'function from_scalar(s) {\n' > "$SHELLSPEC_TMPBASE/broken.awk" && echo "$SHELLSPEC_TMPBASE/broken.awk" ;;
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
  End
End
