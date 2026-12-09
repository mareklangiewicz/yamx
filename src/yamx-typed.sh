# shellcheck shell=sh disable=SC3043,SC2086,SC2034,SC2154,SC1003,SC2141
# ShellCheck: field splitting under set -f is how this file parses (SC2086),
# operations run in subshell bodies by design (SC2030, SC2031), functions
# share state through globals (SC2034, SC2154), and IFS='\' splits on
# backslashes (SC1003, SC2141). `local` is a supported extension (SC3043).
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

# A plain scalar reads as itself exactly when this holds: 1.1 readers turn
# the excluded words into booleans or null in any case form, and integers
# never start with a letter, _ or /.
yamx__typed_plainstring() {
  case $1 in
    [Nn][Uu][Ll][Ll] | [Tt][Rr][Uu][Ee] | [Ff][Aa][Ll][Ss][Ee] | [Yy][Ee][Ss] | [Nn][Oo] | \
    [Oo][Nn] | [Oo][Ff][Ff] | [Yy] | [Nn]) return 1 ;;
    [A-Za-z_/]*) return 0 ;;
  esac
  return 1
}

# A canonical decimal within +-(2^53-1). The range is checked on the digits,
# so no conversion can round first; 16 digits still fit shell arithmetic.
yamx__typed_int() {
  local digits=${1#-}
  case $1 in 0 | [1-9] | [1-9]*[0-9] | -[1-9] | -[1-9]*[0-9]) ;; *) return 2 ;; esac
  case $digits in *[!0-9]*) return 2 ;; esac
  if [ ${#digits} -gt 16 ] || { [ ${#digits} -eq 16 ] && [ "$digits" -gt 9007199254740991 ]; }; then
    yamx__typed_reject E_RANGE 'integers are limited to +-(2^53-1)'
    return 1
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

yamx_typed_from_scalar() {
  local t
  case $1 in
    '"'*)
      t=${1#?}
      yamx__typed_decode "${t%?}" || return 1
      yamx_kind=str
      return 0 ;;
    null) yamx_kind=null yamx_value=; return 0 ;;
    true | false) yamx_kind=bool yamx_value=$1; return 0 ;;
    -0) yamx__typed_reject E_RANGE '-0 is not an integer in every reader'; return 1 ;;
  esac
  yamx__typed_int "$1"
  case $? in
    0) yamx_kind=int yamx_value=$1; return 0 ;;
    1) return 1 ;;
  esac
  yamx__typed_plainstring "$1" ||
    { yamx__typed_reject E_SPELLING 'unsupported plain spelling; double-quote a string'; return 1; }
  yamx_kind=str yamx_value=$1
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

yamx_typed_to_scalar() {
  case $1 in
    str) yamx__typed_write "$2" ;;
    int)
      # Writers judge the value (#29): -0 is written 0.
      case $2 in
        -0) yamx_value=0 ;;
        *)
          yamx__typed_int "$2"
          case $? in
            0) yamx_value=$2 ;;
            1) return 1 ;;
            *) yamx__typed_reject E_VALUE 'expected a decimal integer' ;;
          esac ;;
      esac ;;
    bool)
      case $2 in
        true | false) yamx_value=$2 ;;
        *) yamx__typed_reject E_VALUE 'expected true or false' ;;
      esac ;;
    null)
      [ -z "$2" ] || { yamx__typed_reject E_VALUE 'a null record has an empty value'; return 1; }
      yamx_value=null ;;
    *) yamx__typed_reject E_VALUE 'typed records are str, int, bool or null' ;;
  esac
}
