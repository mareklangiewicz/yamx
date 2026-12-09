Describe 'Shell library (#24)'
  # Library behavior with no JS or Lua counterpart: separators, standard
  # input, resolver functions and the caller's environment. The CLIs share the
  # record checks (spec/cli_spec.sh).
  Skip if 'the shell library only' not_shell
  Skip if 'YAM(B) examples' without_b

  # yamx OPERATION ARGS...: the library function in the shell under test.
  yamx() { library 'operation=$1 && shift && "yamx_$operation" "$@"' "$@"; }
  # yamx_with FILE OPERATION ARGS...: the same, with FILE's functions sourced.
  yamx_with() { library '. "$1" && operation=$2 && shift 2 && "yamx_$operation" "$@"' "$@"; }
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
            --resolver typed - > "$SHELLSPEC_TMPBASE/rs-records" &&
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
        When call with_input parse --resolver typed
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
        'parse --resolver missing' 'unknown resolver'
        'parse --resolver a-b' 'unknown resolver'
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

  Describe 'resolver functions (ADR 0001)'
    # A resolver NAME is two shell functions, NAME_from_scalar SCALAR and
    # NAME_to_scalar KIND VALUE, called in the library's shell. Each sets
    # yamx_value (from_scalar may also set yamx_kind, preset to scalar), or
    # rejects by setting yamx_code and yamx_message and returning 1.
    resolver() {
      cat > "$SHELLSPEC_TMPBASE/flags.sh" <<'EOF'
flags_from_scalar() {
  case $1 in
    yes | no) yamx_kind=flag ;;
    NO) yamx_code=E_SPELLING yamx_message='write no'; return 1 ;;
  esac
  yamx_value=$1
}
flags_to_scalar() {
  case $1:$2 in
    flag:yes) yamx_value=yes ;;
    flag:*) yamx_value=no ;;
    *) yamx_value=$2 ;;
  esac
}
EOF
    }
    BeforeEach resolver
    flags() {
      input="$SHELLSPEC_TMPBASE/flags input"
      cat > "$input"
      operation=$1
      shift
      yamx_with "$SHELLSPEC_TMPBASE/flags.sh" "$operation" "$@" "$input"
    }

    It 'sets record kinds through from_scalar'
      Data
        #|a: yes
        #|b: "x"
      End
      When call flags parse --resolver flags
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|flag|a|yes' '1|scalar|b|"x"')"
    End

    It 'restores the caller IFS before invoking a resolver'
      parse_with_ifs() {
        library '
          IFS="|"
          inherited_from_scalar() {
            [ "$IFS" = "|" ] && yamx_typed_from_scalar "$1"
          }
          inherited_to_scalar() { yamx_typed_to_scalar "$@"; }
          yamx_parse --resolver inherited -
        '
      }
      Data
        #|"a:b": "a\"b"
        #|next: value # comment
      End
      When call parse_with_ifs
      The status should be success
      The output should eq "$(printf '%s\n' '0|map||' '1|str|a:b|a"b' '1|str|next|value')"
    End

    It 'reports a hook rejection on its input line, with the path'
      Data
        #|a: yes
        #|# comment
        #|b: NO
      End
      When call flags validate --resolver flags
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
      When call flags parse --resolver flags
      The status should eq 1
      The output should be blank
      The stderr should eq 'E_SPELLING line 7: write no (at items[1][1].flag)'
    End

    It 'writes through to_scalar, still checking every scalar'
      Data printf '%s\n' '0|map||' '1|flag|a|anything' '1|scalar|b|a: b'
      When call flags generate --resolver flags
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SCALAR line 3:'
    End

    It 'treats a hook that fails without a code as a resolver failure, exit 2'
      broken() {
        printf 'a: x\n' > "$SHELLSPEC_TMPBASE/broken input"
        library 'broken_from_scalar() { return 3; }; broken_to_scalar() { :; }; yamx_parse --resolver broken "$1"' \
          "$SHELLSPEC_TMPBASE/broken input"
      }
      When call broken
      The status should eq 2
      The output should be blank
      The stderr should start with 'E_IO:'
    End

    It 'refuses a NAME whose functions are not both defined, as a usage error'
      Data 'a: x'
      When call with_input parse --resolver flags
      The status should eq 2
      The output should be blank
      The stderr should include 'unknown resolver'
    End

    Context 'UTF-8 a resolver writes (#22)'
      # to_scalar can write bytes that never passed the input check, so the
      # scalar check applies the character rule itself.
      utf8_resolver() {
        cat > "$SHELLSPEC_TMPBASE/utf8.sh" <<'EOF'
utf8_from_scalar() { yamx_value=$1; }
utf8_to_scalar() {
  case $1 in
    cafe) yamx_value=$(printf '"caf\303\251"') ;;
    nel) yamx_value=$(printf '"\302\205"') ;;
    bom) yamx_value=$(printf '"\357\273\277"') ;;
    surrogate) yamx_value=$(printf '"\355\240\200"') ;;
    plain) yamx_value=$(printf 'caf\303\251') ;;
    *) yamx_value=$2 ;;
  esac
}
EOF
      }
      BeforeEach utf8_resolver
      Parameters
        cafe 0 ''
        nel 1 'E_SCALAR line 2:'
        bom 1 'E_SCALAR line 2:'
        surrogate 1 'E_SCALAR line 2:'
        plain 1 'E_SCALAR line 2:'
      End
      It "checks the $1 scalar"
        utf8() {
          printf '%s\n' '0|seq||' "1|$1||x" > "$SHELLSPEC_TMPBASE/utf8 records"
          yamx_with "$SHELLSPEC_TMPBASE/utf8.sh" generate --resolver utf8 "$SHELLSPEC_TMPBASE/utf8 records"
        }
        When call utf8 "$1"
        The status should eq "$2"
        if [ "$2" = 0 ]; then
          The output should eq "$(printf '%b' '- "caf\0303\0251"')"
        else
          The output should be blank
          The stderr should start with "$3"
        fi
      End
    End

    It 'checks a written scalar holding a truncated sequence'
      Skip if 'zsh checks UTF-8 structure only partly (ADR 0001)' zsh_utf8_gap
      cut() {
        printf '%s\n' '0|seq||' '1|cut||x' > "$SHELLSPEC_TMPBASE/cut records"
        library 'cut_from_scalar() { :; }; cut_to_scalar() { yamx_value=$(printf "\"\\303\""); }
          yamx_generate --resolver cut "$1"' "$SHELLSPEC_TMPBASE/cut records"
      }
      When call cut
      The status should eq 1
      The output should be blank
      The stderr should start with 'E_SCALAR line 2:'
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
