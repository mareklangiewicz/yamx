Describe 'Next shell library (#24)'
  # Library behavior with no JS or Lua counterpart: separators, standard
  # input, resolver files, transport records and the caller's environment.
  Skip if 'the shell library only' [ "${YAMX_IMPL:-shell}" != shell ]

  # yamx OPERATION ARGS...: source the library in the shell under test.
  yamx() {
    "${YAMX_SHELL:-sh}" -c '. ./src/next/yamx.sh && operation=$1 && shift && "yamx_$operation" "$@"' sh "$@"
  }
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

    It 'rejects TAB inside records separated by something else'
      Data printf '0|map||\n1|scalar|a|x\ty\n'
      When call with_input generate --resolver raw
      The status should eq 1
      The stderr should start with 'E_CHARACTER line 2:'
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

    It 'loads a relative resolver path from the caller directory'
      relative() (
        library=$PWD/src/next/yamx.sh
        cd "$SHELLSPEC_TMPBASE" && printf 'a: yes\n' | "${YAMX_SHELL:-sh}" -c '. "$1" && yamx_parse --resolver flags.awk -' sh "$library"
      )
      When call relative
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|flag|a|yes')"
    End
  End

  Describe 'transport records'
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
        When call with_input generate --resolver raw
        The status should eq 1
        The output should be blank
        The stderr should start with "$2"
      End
    End
  End

  Describe "the caller's environment"
    It 'keeps the caller EXIT trap, variables, options, locale and umask'
      caller() {
        "${YAMX_SHELL:-sh}" -c '
          trap "echo caller-exit" EXIT
          set -eu
          file=mine workspace=mine profile=mine sep=mine LC_ALL=POSIX
          umask 022
          mask=$(umask)
          . ./src/next/yamx.sh
          printf "a: x\na: y\n" | yamx_validate - || echo "failed $?"
          printf "a: x\n" | yamx_parse - > /dev/null
          echo "$file $workspace $profile $sep $LC_ALL"
          [ "$mask" = "$(umask)" ] && echo umask-kept
        '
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
