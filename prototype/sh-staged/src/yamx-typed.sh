# shellcheck shell=sh disable=SC2016,SC3043,SC2086,SC2034,SC2154,SC1003,SC2141
# ShellCheck: field splitting under set -f is how this file parses (SC2086),
# operations run in subshell bodies by design (SC2030, SC2031), functions
# share state through globals (SC2034, SC2154), and IFS='\' splits on
# backslashes (SC1003, SC2141). `local` is in all four shells (SC3043).
# The YAMX typed resolver (#25) for the shell core, as the resolver NAME
# yamx_typed (ADR 0001). Source the core first, then this file:
#
#   . ./yamx.sh && . ./yamx-typed.sh
#   yamx_parse --resolver typed config.yaml
#
# It reads only spellings that common YAML 1.1 and 1.2 readers all read the
# same way (#18) and writes records of kind str, int, bool or null. A str
# record holds the exact decoded string: the bytes the core accepts, plus LF,
# TAB and CR (#22). Names other than the two hooks start with yamx__typed_.

# Reject with a code; the core adds the line and the path.
yamx__typed_reject() {
  yamx_code=$1 yamx_message=$2
  return 1
}

# A plain scalar reads as itself exactly when this holds: integers never
# start with a letter, _ or /, and 1.1 readers turn the reserved words
# (yamx.sh) into booleans or null.
shc_matcher yamx__typed_plainstring '$1' <<'RULES'
[A-Za-z_/]*      => ! yamx__reserved "$1"
*                => return 1
RULES

# A canonical decimal, as every reader reads it: digits after at most a
# minus, and no leading zero.
shc_matcher yamx__typed_decimal '$1' <<'RULES'
0 | [1-9] | -[1-9]               => return 0
'' | 0* | -0* | - | ?*-* | *[!0-9-]*  => return 1
*                                => return 0
RULES

# Within +-(2^53-1). The range is checked on the digits, so no conversion
# can round first; 16 digits still fit shell arithmetic.
yamx__typed_range() {
  local digits=${1#-}
  if [ ${#digits} -gt 16 ] || { [ ${#digits} -eq 16 ] && [ "$digits" -gt 9007199254740991 ]; }; then
    yamx__typed_reject E_RANGE 'integers are limited to +-(2^53-1)'
  fi
}

# A double-quoted scalar is a string. One split on backslashes decodes it, so
# the cost stays linear: an empty field is an escaped backslash, and every
# other field starts with the character its backslash escapes. The other
# YAML escapes wait for a real need (#22).
yamx__typed_decode() {
  case $1 in *\\*) ;; *) yamx_value=$1; return 0 ;; esac
  local ifs=$IFS f esc=1 d
  IFS='\'
  set -- ${1}x
  IFS=$ifs
  yamx__cat0
  yamx__cat "$1"
  shift
  for f do
    if [ -z "$esc" ]; then
      yamx__cat "$f"
      esc=1
    elif [ -z "$f" ]; then
      yamx__cat '\'
      esc=
    else
      case $f in
        n*) d=$yamx__lf ;;
        t*) d=$yamx__tab ;;
        r*) d=$yamx__cr ;;
        '"'*) d='"' ;;
        *) yamx__typed_reject E_ESCAPE 'only \" \\ \n \t and \r are escapes'; return 1 ;;
      esac
      yamx__cat "$d${f#?}"
    fi
  done
  yamx_value=$yamx__acc$yamx__buf
  yamx_value=${yamx_value%x}
}

# Reading: which spellings mean what.
shc_matcher yamx_typed_from_scalar '$1' <<'RULES'
'"'*            => yamx__typed_quoted "$1"
null            => yamx_kind=null yamx_value=
true | false    => yamx_kind=bool yamx_value=$1
-0              => yamx__typed_reject E_RANGE '-0 is not an integer in every reader'
[A-Za-z_/]*     => yamx__typed_word "$1"
*               => yamx__typed_number "$1"
RULES
yamx__typed_quoted() {
  local t=${1#?}
  yamx__typed_decode "${t%?}" && yamx_kind=str
}
yamx__typed_word() {
  yamx__typed_plainstring "$1" || { yamx__typed_spelling; return; }
  yamx_kind=str yamx_value=$1
}
yamx__typed_number() {
  yamx__typed_decimal "$1" || { yamx__typed_spelling; return; }
  yamx__typed_range "$1" && yamx_kind=int yamx_value=$1
}
yamx__typed_spelling() {
  yamx__typed_reject E_SPELLING 'unsupported plain spelling; double-quote a string'
}

# Plain when it reads back as the same string, otherwise double-quoted with
# UTF-8 raw and only the five escapes. The core checks the result again.
yamx__typed_write() {
  yamx_is_string "$1" ||
    { yamx__typed_reject E_STRING 'strings hold LF, TAB, CR and the characters the core accepts'; return 1; }
  if yamx_is_scalar "$1" && yamx__typed_plainstring "$1"; then
    yamx_value=$1
    return 0
  fi
  yamx__escape "$1"
  yamx_value="\"$yamx__out\""
}

# Writing: what each record kind may hold.
shc_matcher yamx_typed_to_scalar '$1' <<'RULES'
str     => yamx__typed_write "$2"
int     => yamx__typed_writeint "$2"
bool    => yamx__typed_writebool "$2"
null    => yamx__typed_writenull "$2"
*       => yamx__typed_reject E_VALUE 'typed records are str, int, bool or null'
RULES
# Writers judge the value (#29): -0 is written 0.
yamx__typed_writeint() {
  case $1 in -0) yamx_value=0; return ;; esac
  yamx__typed_decimal "$1" || { yamx__typed_reject E_VALUE 'expected a decimal integer'; return; }
  yamx__typed_range "$1" && yamx_value=$1
}
yamx__typed_writebool() {
  case $1 in
    true | false) yamx_value=$1 ;;
    *) yamx__typed_reject E_VALUE 'expected true or false' ;;
  esac
}
yamx__typed_writenull() {
  [ -z "$1" ] || { yamx__typed_reject E_VALUE 'a null record has an empty value'; return; }
  yamx_value=null
}
