# shellcheck shell=sh disable=SC3043,SC2086,SC2034,SC2154
# ShellCheck: field splitting under set -f is how this file parses (SC2086),
# operations run in subshell bodies by design (SC2030, SC2031), functions
# share state through globals (SC2034, SC2154), and IFS='\' splits on
# backslashes (SC1003, SC2141). `local` is in all four shells (SC3043).
# YAMX JSON export add-on (#26) for the shell core library. Source the core
# first, then this file, and export parse records:
#
#   . ./yamx.sh && . ./yamx-typed.sh && . ./yamx-json.sh
#   yamx_parse --resolver typed config.yaml > records
#   yamx_json [--sep C] [--rs C] records|-
#
# It serializes records, never document text (#20). It accepts the kinds str,
# int, bool and null (typed) and scalar (raw, exported as a string with its
# quotes), with exactly the typed value range. The core's generate checks the
# records first, so structure, keys, depth and duplicates are checked in one
# place, with the same codes and record lines. Output is atomic.

yamx_json() (
  if ! command -v yamx__main > /dev/null 2>&1; then
    printf 'E_IO: source yamx.sh before yamx-json.sh\n' >&2
    exit 2
  fi
  # The core's options; this add-on takes only --sep and --rs.
  profile='' sep='|' rs=$yamx__lf resolver=''
  yamx__options 1 "$@"
  shift "$yamx__nopt"
  if [ "$#" -ne 1 ] || [ -n "$profile$resolver" ]; then
    printf 'usage: yamx_json [--sep C] [--rs C] FILE|-\n' >&2
    exit 2
  fi
  # The core's generate, with the typed range as its resolver and this
  # add-on's writer in place of YAML.
  yamx__write=yamx__json_record
  yamx__usage='yamx_json [--sep C] [--rs C] FILE|-'
  yamx__main generate --sep "$sep" --rs "$rs" --resolver yamx__json "$1"
)

# The typed value range as a resolver for the core's generate checks: the
# same rules as yamx-typed.sh's to_scalar, plus raw scalar records. The YAML
# text is discarded, so every scalar is a placeholder that both profiles
# accept, as in toJSON and to_json: only the structure follows the profile.
yamx__json_from_scalar() { yamx_value=$1; }
yamx__json_to_scalar() {
  yamx_value='"x"'
  case $1 in
    # Strings, and raw scalars exported as strings, hold the typed range (#22).
    str | scalar)
      yamx_is_string "$2" && return 0
      yamx_code=E_STRING yamx_message='strings hold LF, TAB, CR and the characters the core accepts' ;;
    int)
      case $2 in
        0 | -0 | [1-9] | [1-9]*[0-9] | -[1-9] | -[1-9]*[0-9]) ;;
        *) yamx_code=E_VALUE yamx_message='expected a decimal integer'; return 1 ;;
      esac
      local digits=${2#-}
      case $digits in *[!0-9]*) yamx_code=E_VALUE yamx_message='expected a decimal integer'; return 1 ;; esac
      [ ${#digits} -gt 16 ] || { [ ${#digits} -eq 16 ] && [ "$digits" -gt 9007199254740991 ]; } || return 0
      yamx_code=E_RANGE yamx_message='integers are limited to +-(2^53-1)' ;;
    bool)
      case $2 in true | false) return 0 ;; esac
      yamx_code=E_VALUE yamx_message='expected true or false' ;;
    null)
      [ -n "$2" ] || return 0
      yamx_code=E_VALUE yamx_message='a null record has an empty value' ;;
    *) yamx_code=E_VALUE yamx_message='exported records are str, int, bool, null or scalar' ;;
  esac
  return 1
}

# Checked records to JSON, one line per record. A record is written once the
# next one's depth is known: it decides whether a collection is empty, how
# many collections close and whether a comma follows. Depth is at most 32.
# Called with a record's depth, kind, key and value, then once with none.
yamx__json_record() {
  local next last='' container='' children='' value line d close
  if [ "$#" -eq 0 ]; then next=0 last=1; else next=$1; fi
  if [ -n "${yamx__jkind-}" ]; then
    case $yamx__jkind in map | seq) container=1 ;; esac
    [ -z "$container" ] || [ -n "$last" ] || [ "$next" -le "$yamx__jdepth" ] || children=1
    case $yamx__jkind in
      map) if [ -n "$children" ]; then value='{'; else value='{}'; fi ;;
      seq) if [ -n "$children" ]; then value='['; else value='[]'; fi ;;
      null) value=null ;;
      int) case $yamx__jvalue in -0) value=0 ;; *) value=$yamx__jvalue ;; esac ;;
      bool) value=$yamx__jvalue ;;
      *) yamx__escape "$yamx__jvalue"; value="\"$yamx__out\"" ;;
    esac
    shc_get line "yamx__J_$yamx__jdepth"
    # Keys are plain or quoted text without " or \, so they need no escapes.
    [ -z "$yamx__jkey" ] || line="$line\"$yamx__jkey\": "
    line=$line$value
    if [ -n "$children" ]; then
      shc_set "yamx__O_$yamx__jdepth" "$yamx__jkind"
      printf '%s\n' "$line" 2> /dev/null || yamx__io 'cannot write output'
    else
      d=$((yamx__jdepth - 1))
      while [ "$d" -ge "$next" ]; do
        printf '%s\n' "$line" 2> /dev/null || yamx__io 'cannot write output'
        shc_get line "yamx__J_$d"
        shc_get close "yamx__O_$d"
        if [ "$close" = map ]; then line="$line}"; else line="$line]"; fi
        d=$((d - 1))
      done
      [ -n "$last" ] || line="$line,"
      printf '%s\n' "$line" 2> /dev/null || yamx__io 'cannot write output'
    fi
  else
    # The indentation by depth: two spaces per level.
    d=0 line=
    while [ "$d" -le 32 ]; do
      shc_set "yamx__J_$d" "$line"
      line="$line  "
      d=$((d + 1))
    done
  fi
  [ -z "$last" ] || return 0
  yamx__jdepth=$1 yamx__jkind=$2 yamx__jkey=$3 yamx__jvalue=$4
}

# A document's JSON, for the CLI: the core's internal visit operation parses
# FILE with the CLI's profile and resolver, checks every value against the
# typed range in pass 1 and writes JSON in pass 2, so no records are staged.
yamx__json_document() (
  yamx__check=yamx__json_value
  yamx__write=yamx__json_record
  yamx__main visit "$@"
)
yamx__json_value() {
  case $2 in map | seq) return 0 ;; esac
  yamx__json_to_scalar "$2" "$4"
}
