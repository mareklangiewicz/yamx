Describe 'Shell library (#24)'
  # Library behavior with no JS or Lua counterpart: separators, standard
  # input, resolver files and the caller's environment. The CLIs share the
  # record checks (spec/cli_spec.sh).
  Skip if 'the shell library only' not_shell
  Skip if 'YAM(B) examples' without_b

  # yamx OPERATION ARGS...: the library function in the shell under test.
  yamx() { library 'operation=$1 && shift && "yamx_$operation" "$@"' "$@"; }
  # The rest of the arguments go before FILE; standard input is the input.
  with_input() {
    input="$SHELLSPEC_TMPBASE/library input with 'quote' \$(exit 9)"
    cat > "$input"
    operation=$1
    shift
    yamx "$operation" "$@" "$input"
  }

  Describe 'separators'
    It 'keeps any separator inside the last field'
      Data
        #|title: a|b,c;d
      End
      When call with_input parse --sep ';'
      The status should be success
      The output should eq "$(printf '%s\n' '0;map;;' '1;scalar;title;a|b,c;d')"
    End

    It 'accepts TAB, and TAB-separated records for generate'
      tab_roundtrip() {
        tab=$(printf '\t')
        printf 'items:\n  - x\n' | yamx parse --sep "$tab" - > "$SHELLSPEC_TMPBASE/records" &&
          yamx generate --sep "$tab" --resolver raw "$SHELLSPEC_TMPBASE/records"
      }
      When call tab_roundtrip
      The status should be success
      The output should eq "$(printf '%s\n' 'items:' '  - x')"
    End

    Describe 'record terminators (#22)'
      rs_byte() { printf '\036'; }
      It 'parses with --rs, and yamx_json exports the records under the same --rs'
        rs_json() {
          printf '%s\n' 'v: "a\nb"' '"k|x": 1' | yamx parse --sep "$(printf '\t')" --rs "$(rs_byte)" \
            --resolver "${YAMX_DIR:-src}/yamx-typed.awk" - > "$SHELLSPEC_TMPBASE/rs-records" &&
            yamx json --sep "$(printf '\t')" --rs "$(rs_byte)" "$SHELLSPEC_TMPBASE/rs-records"
        }
        When call rs_json
        The status should be success
        The output should eq "$(printf '%s\n' '{' '  "v": "a\nb",' '  "k|x": 1' '}')"
      End

      It 'refuses an LF value under the default terminator in the library too'
        Data
          #|v: "a\nb"
        End
        When call with_input parse --resolver "${YAMX_DIR:-src}/yamx-typed.awk"
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_RECORD line 1:'
      End

      It 'refuses a terminator other than LF or a C0 control in yamx_json'
        When call yamx json --rs ';' -
        The status should eq 2
        The output should be blank
        The stderr should include 'unsupported record terminator'
      End

      It 'reads LF-terminated records in yamx_json by default'
        Data printf '%b' '0|map||\n1|str|v|a\tb\n'
        When call with_input json
        The status should be success
        The output should eq "$(printf '%s\n' '{' '  "v": "a\tb"' '}')"
      End
    End

    Context 'strings yamx_json cannot export (#22)'
      # JSON export takes the typed range, so a string or raw scalar holding
      # a character the core refuses is E_STRING on its record line.
      Parameters
        str 'a\0302\0205'
        scalar '"a\0342\0200\0250"'
      End
      It "rejects a $1 record holding a refused character with E_STRING"
        Data printf '%b' '0|map||\n' "1|$1|v|$2\n"
        When call with_input json
        The status should eq 1
        The output should be blank
        The stderr should start with 'E_STRING line 2:'
      End
    End

    It 'carries TAB inside records separated by something else, leaving a raw scalar to the scalar check (#22)'
      Data printf '%b' '0|map||\n1|scalar|a|x\ty\n'
      When call with_input generate --resolver raw
      The status should eq 1
      The stderr should start with 'E_SCALAR line 2:'
    End

    Context 'characters that can occur in a depth, kind or key'
      Parameters
        'a' '1' '_' '$' '.' '/' '-' ' ' '||' ''
      End
      It "refuses the separator <$1> as a usage error"
        Data 'a: x'
        When call with_input parse --sep "$1"
        The status should eq 2
        The output should be blank
        The stderr should include 'unsupported separator'
      End
    End
  End

  Describe 'input'
    It 'reads standard input from -'
      read_stdin() { printf 'a: x\n' | yamx parse -; }
      When call read_stdin
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|scalar|a|x')"
    End

    It 'treats quotes and command substitutions in paths as literal data'
      Data 'a: x'
      When call with_input validate
      The status should be success
      The stderr should be blank
    End

    Context 'usage and I/O errors exit 2 with no output'
      Parameters
        'parse --profile X' 'unknown profile'
        'generate' 'generate requires --resolver'
        'parse --resolver ./missing.awk' 'E_IO'
        'parse extra' 'usage'
      End
      It "for <$1>"
        Data 'a: x'
        When call with_input $1
        The status should eq 2
        The output should be blank
        The stderr should include "$2"
      End
    End

    It 'reports a missing file as an I/O error'
      When call yamx parse "$SHELLSPEC_TMPBASE/missing"
      The status should eq 2
      The stderr should start with 'E_IO:'
    End
  End

  Describe 'resolver files'
    # A user resolver is a few lines of awk defining both hooks.
    resolver() {
      cat > "$SHELLSPEC_TMPBASE/flags.awk" <<'EOF'
function from_scalar(s) {
  if (s == "yes" || s == "no") yamx_kind = "flag"
  else if (s == "NO") { yamx_code = "E_SPELLING"; yamx_message = "write no" }
  return s
}
function to_scalar(kind, value) {
  if (kind == "flag") return value == "yes" ? "yes" : "no"
  return value
}
EOF
    }
    BeforeEach resolver

    It 'sets record kinds through from_scalar'
      Data
        #|a: yes
        #|b: "x"
      End
      When call with_input parse --resolver "$SHELLSPEC_TMPBASE/flags.awk"
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|flag|a|yes' '1|scalar|b|"x"')"
    End

    It 'reports a hook rejection on its input line, with the path'
      Data
        #|a: yes
        #|# comment
        #|b: NO
      End
      When call with_input validate --resolver "$SHELLSPEC_TMPBASE/flags.awk"
      The status should eq 1
      The stderr should eq 'E_SPELLING line 3: write no (at b)'
    End

    It 'names nested keys and sequence indexes from 0 in the path, as JS does'
      Data
        #|items:
        #|  - x
        #|  -
        #|    -
        #|      flag: yes
        #|    -
        #|      flag: NO
      End
      When call with_input parse --resolver "$SHELLSPEC_TMPBASE/flags.awk"
      The status should eq 1
      The output should be blank
      The stderr should eq 'E_SPELLING line 7: write no (at items[1][1].flag)'
    End

    It 'writes through to_scalar, still checking every scalar'
      Data printf '%s\n' '0|map||' '1|flag|a|anything' '1|scalar|b|a: b'
      When call with_input generate --resolver "$SHELLSPEC_TMPBASE/flags.awk"
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SCALAR line 3:'
    End

    Context 'UTF-8 a resolver writes (#22)'
      # to_scalar can write bytes that never passed the input check, so the
      # scalar check applies the character rule itself.
      utf8_resolver() {
        cat > "$SHELLSPEC_TMPBASE/utf8.awk" <<'EOF'
function from_scalar(s) { return s }
function to_scalar(kind, value) {
  if (kind == "cafe") return "\"caf\303\251\""
  if (kind == "nel") return "\"\302\205\""
  if (kind == "bom") return "\"\357\273\277\""
  if (kind == "cut") return "\"\303\""
  if (kind == "surrogate") return "\"\355\240\200\""
  if (kind == "plain") return "caf\303\251"
  return value
}
EOF
      }
      BeforeEach utf8_resolver
      Parameters
        cafe 0 ''
        nel 1 'E_SCALAR line 2:'
        bom 1 'E_SCALAR line 2:'
        cut 1 'E_SCALAR line 2:'
        surrogate 1 'E_SCALAR line 2:'
        plain 1 'E_SCALAR line 2:'
      End
      It "checks the $1 scalar"
        Data printf '%s\n' '0|seq||' "1|$1||x"
        When call with_input generate --resolver "$SHELLSPEC_TMPBASE/utf8.awk"
        The status should eq "$2"
        if [ "$2" = 0 ]; then
          The output should eq "$(printf '%b' '- "caf\0303\0251"')"
        else
          The output should be blank
          The stderr should start with "$3"
        fi
      End
    End

    It 'loads a relative resolver path from the caller directory'
      relative() (
        library=$(cd "${YAMX_DIR:-src}" && pwd)/yamx.sh
        cd "$SHELLSPEC_TMPBASE" && printf 'a: yes\n' | "${YAMX_SHELL:-sh}" -c '. "$1" && yamx_parse --resolver flags.awk -' sh "$library"
      )
      When call relative
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|flag|a|yes')"
    End
  End

  Describe "the caller's environment"
    It 'keeps the caller EXIT trap, variables, options, locale and umask'
      caller() {
        "${YAMX_SHELL:-sh}" -c '
          library=$0
          trap "echo caller-exit" EXIT
          set -eu
          file=mine workspace=mine profile=mine sep=mine LC_ALL=POSIX
          umask 022
          mask=$(umask)
          . "$library/yamx.sh"
          printf "a: x\na: y\n" | yamx_validate - || echo "failed $?"
          printf "a: x\n" | yamx_parse - > /dev/null
          echo "$file $workspace $profile $sep $LC_ALL"
          [ "$mask" = "$(umask)" ] && echo umask-kept
        ' "${YAMX_DIR:-src}"
      }
      When call caller
      The status should be success
      The output should eq "$(printf '%s\n' 'failed 1' 'mine mine mine mine POSIX' 'umask-kept' 'caller-exit')"
      The stderr should start with 'E_DUPLICATE line 2:'
    End

    It 'removes its private workspace after success and failure'
      workspaces() {
        dir="$SHELLSPEC_TMPBASE/private-tmp"
        mkdir -p "$dir"
        printf 'a: x\n' | TMPDIR=$dir yamx parse - > /dev/null
        printf 'a: "x\n' | TMPDIR=$dir yamx parse - 2> /dev/null
        printf 'a: x\n' | TMPDIR=$dir yamx generate --resolver raw - 2> /dev/null
        ls -A "$dir"
      }
      When call workspaces
      The status should be success
      The output should be blank
    End
  End
End
