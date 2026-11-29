# YAMX core library (#24) for YAM(M) and YAM(B), for dash, bash, native zsh
# and BusyBox ash.
# Source it, then call yamx_validate, yamx_parse or yamx_generate:
#
#   . ./yamx.sh
#   yamx_parse [--profile M|B] [--sep C] [--rs C] [--resolver raw|PATH] FILE|-
#
# It only defines functions. Each has a subshell body, so its locale, umask,
# traps and variables never leak into the caller. Runtime dependencies are
# POSIX od, awk, sort, cat, mkdir and rm. Input is never evaluated as code.
#
# Parse output is one record per node, in preorder:
#   depth SEP kind SEP key SEP value RS
# RS is LF unless --rs picks another C0 control byte (#22).
# Kinds are map, seq and scalar (or a resolver's kinds); under the raw
# resolver a scalar record's value is the scalar itself, quotes included. The
# value is the last field, so it may contain SEP. A resolver is an awk file
# defining from_scalar(s) and to_scalar(kind, value); see yamx__core below for
# the hook protocol.

yamx_validate() ( yamx__main validate "$@" )
yamx_parse() ( yamx__main parse "$@" )
yamx_generate() ( yamx__main generate "$@" )

yamx__main() (
  LC_ALL=C
  export LC_ALL
  set +eu
  operation=$1
  shift
  usage() {
    printf 'usage: yamx_%s [--profile M|B] [--sep C] [--rs C] [--resolver raw|PATH] FILE|-\n' "$operation" >&2
    [ -z "$1" ] || printf '%s\n' "$1" >&2
    exit 2
  }
  io_error() {
    printf 'E_IO: %s\n' "$1" >&2
    exit 2
  }
  profile=B
  sep='|'
  rs=$(printf '\nx')
  rs=${rs%x}
  resolver=
  while [ "$#" -gt 1 ]; do
    case $1 in
      --profile) profile=$2 ;;
      --sep) sep=$2 ;;
      --rs) rs=$2 ;;
      --resolver) resolver=$2 ;;
      --) shift; break ;;
      *) break ;;
    esac
    shift 2
  done
  [ "$#" -eq 1 ] || usage ''
  file=$1
  case $profile in M|B) ;; *) usage "unknown profile: $profile" ;; esac
  yamx__sep "$sep" || usage 'unsupported separator'
  yamx__rs "$rs" || usage 'unsupported record terminator'
  if [ "$operation" = generate ] && [ -z "$resolver" ]; then
    usage 'generate requires --resolver'
  fi
  for utility in od awk sort cat mkdir rm; do
    command -v "$utility" >/dev/null 2>&1 || io_error "missing utility: $utility"
  done
  case $resolver in
    ''|raw) ;;
    *)
      if [ ! -f "$resolver" ] || [ ! -r "$resolver" ]; then io_error 'expected a readable resolver file'; fi
      # awk reads "-f -" as standard input; anchor relative paths.
      case $resolver in /*) ;; *) resolver=./$resolver ;; esac
      ;;
  esac
  if [ "$file" != - ]; then
    if [ ! -f "$file" ] || [ ! -r "$file" ]; then io_error 'expected a readable regular file or -'; fi
  fi

  # umask protects every intermediate file.
  umask 077
  workspace=$(yamx__workspace) || io_error 'cannot create temporary directory'
  # Every exit below goes through finish, so cleanup never depends on how a
  # shell runs EXIT traps inside functions (zsh runs them when the function
  # returns). Signals still clean up.
  finish() {
    rm -rf "$workspace"
    exit "$1"
  }
  trap 'finish 2' HUP INT TERM PIPE
  fail_io() {
    printf 'E_IO: %s\n' "$1" >&2
    finish 2
  }
  # Standard input is staged once: the input is read twice (od, then awk).
  if [ "$file" = - ]; then
    cat > "$workspace/input" || fail_io 'cannot stage standard input'
    file=$workspace/input
  fi
  # Report an awk stage's diagnostic, or an I/O error when it left none.
  stage_failed() {
    if [ -s "$workspace/error" ]; then
      cat "$workspace/error" >&2
      finish 1
    fi
    fail_io "$1 (awk exit $2)"
  }

  # Inspect numeric bytes before shell read: shells may silently discard NUL.
  # Separate commands preserve od failure status without non-POSIX pipefail.
  od -A n -t u1 -v < "$file" > "$workspace/bytes" || fail_io 'cannot inspect input'
  tab=$(printf '\t')
  # Records end with the terminator, and under another terminator LF is value
  # text; documents end lines with LF.
  records=0
  term=10
  if [ "$operation" = generate ]; then
    records=1
    term=$(printf '%s' "$rs" | od -A n -t u1) || fail_io 'cannot inspect the record terminator'
  fi
  utf8=0
  [ "$profile" = B ] && utf8=1
  # The one character rule (#22): printable ASCII and LF, and in B
  # well-formed UTF-8 (Unicode table 3-7) for the code points from U+00A0
  # that YAML 1.1 and 1.2 both read as one ordinary character: no C1
  # controls, U+2028, U+2029, U+FEFF, U+FFFE or U+FFFF. The bounds on the
  # first continuation byte exclude overlong forms, surrogates and code
  # points above U+10FFFF. Records also carry TAB and CR, and any
  # well-formed character: whether a key, scalar or string may hold it is
  # the field check's call (E_KEY, E_SCALAR, E_STRING).
  if awk -v records="$records" -v term="$term" -v utf8="$utf8" '
    function reject(code, message) {
      print code " line " line ": " message
      failed = 1
      exit 1
    }
    BEGIN { line = 1 }
    {
      for (i = 1; i <= NF; i++) {
        last = $i + 0
        count++
        if (need) {
          if (last < low || last > high) reject("E_CHARACTER", "malformed UTF-8")
          code = code * 64 + last - 128
          low = 128
          high = 191
          if (!--need && !records && (code < 160 || code == 8232 || code == 8233 || code == 65279 || code == 65534 || code == 65535))
            reject("E_CHARACTER", "unsupported character")
        } else if (last == term) line++
        else if ((last >= 32 && last <= 126) || ((last == 9 || last == 10 || last == 13) && records)) ;
        else if (!utf8 || last < 194 || last > 244) reject("E_CHARACTER", "unsupported byte")
        else {
          low = 128
          high = 191
          if (last < 224) { need = 1; code = last - 192 }
          else if (last < 240) {
            need = 2
            code = last - 224
            if (last == 224) low = 160
            if (last == 237) high = 159
          } else {
            need = 3
            code = last - 240
            if (last == 240) low = 144
            if (last == 244) high = 143
          }
        }
      }
    }
    END {
      if (!failed) {
        if (!count) reject("E_EMPTY", "expected a collection")
        if (need) reject("E_CHARACTER", "truncated UTF-8")
        if (last != term) reject("E_NEWLINE", records ? "expected a final record terminator" : "expected a final LF")
      }
    }
  ' "$workspace/bytes" > "$workspace/error"; then
    :
  else
    stage_failed 'cannot validate bytes' "$?"
  fi

  yamx__core > "$workspace/core.awk" || fail_io 'cannot stage the core program'
  if [ -z "$resolver" ] || [ "$resolver" = raw ]; then
    resolver=$workspace/raw.awk
    yamx__raw > "$resolver" || fail_io 'cannot stage the raw resolver'
  fi
  : > "$workspace/keys" || fail_io 'cannot stage keys'
  : > "$workspace/error" || fail_io 'cannot stage diagnostics'
  # POSIX awk cannot mix program text with -f, hence the staged core file.
  if YAMX_SEP=$sep YAMX_RS=$rs YAMX_KEYS="$workspace/keys" YAMX_ERROR="$workspace/error" \
    awk -v _op="$operation" -v _profile="$profile" -f "$workspace/core.awk" -f "$resolver" \
    < "$file" > "$workspace/output"; then
    :
  else
    stage_failed 'cannot decode or stage input' "$?"
  fi

  # Group equal keys per mapping and order their occurrences. Choose the
  # earliest repeated line across all groups, so diagnostics keep input order.
  sort -t "$tab" -k1,1n -k2,2 -k3,3n "$workspace/keys" > "$workspace/sorted" || fail_io 'cannot sort keys'
  line=$(awk -F "$tab" '
    NR > 1 && $1 == parent && $2 == previous { if (!duplicate || $3 < duplicate) duplicate = $3 }
    { parent = $1; previous = $2 }
    END { if (duplicate) print duplicate }
  ' "$workspace/sorted") || fail_io 'cannot check duplicate keys'
  if [ -n "$line" ]; then
    printf 'E_DUPLICATE line %s: duplicate mapping key\n' "$line" >&2
    finish 1
  fi

  # Invalid input never publishes partial stdout. Output-device failures may.
  if [ "$operation" != validate ]; then
    cat "$workspace/output" 2> /dev/null || fail_io 'cannot write output'
  fi
  finish 0
)

# Whether $1 can separate records: it can never occur in a depth, kind or
# plain key. That is TAB, or one printable character other than a space,
# letter, digit or _ $ . / -; a quoted key holding it is E_RECORD (#22).
# Shared with yamx-json.sh.
yamx__sep() {
  YAMX_SEP=$1 awk 'BEGIN {
    s = ENVIRON["YAMX_SEP"]
    exit !(s == "\t" || (length(s) == 1 && s ~ /[!-~]/ && s !~ "[A-Za-z0-9_$./-]"))
  }'
}

# Whether $1 can end records: LF, or one C0 control byte that no value can
# hold, so not NUL (no shell argument holds it), TAB or CR (#22). Shared with
# yamx-json.sh.
yamx__rs() {
  # The x keeps the trailing control bytes through command substitution.
  set -- "$1" "$(printf '\001\002\003\004\005\006\007\010\012\013\014\016\017\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037x')"
  set -- "$1" "${2%x}"
  [ "${#1}" -eq 1 ] && case $2 in *"$1"*) true ;; *) false ;; esac
}

# Create a private directory and print its path; mkdir is the atomic
# ownership check. Callers set umask 077 first. Shared with yamx-json.sh.
yamx__workspace() (
  attempt=0
  while ! mkdir "${TMPDIR:-/tmp}/yamx.$$.$attempt" 2>/dev/null; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 10 ] || exit 1
  done
  printf '%s\n' "${TMPDIR:-/tmp}/yamx.$$.$attempt"
)

# The built-in raw resolver: scalars are their own values, and only scalar
# records can be written.
yamx__raw() {
  cat <<'EOF'
function from_scalar(s) { return s }
function to_scalar(kind, value) {
  if (kind != "scalar") {
    yamx_code = "E_VALUE"
    yamx_message = "the raw resolver writes only scalar records"
  }
  return value
}
EOF
}

yamx__core() {
  cat <<'EOF'
# The YAMX core in POSIX awk. Core globals and functions start with _, so a
# resolver must not define such names. The hook protocol:
#   from_scalar(s): returns the record value of scalar s; it may set yamx_kind
#     (preset to "scalar").
#   to_scalar(kind, value): returns the scalar to write for a leaf record.
# Either rejects by setting yamx_code (and yamx_message); the core adds the
# line, and on parse the path (keys, and sequence indexes from 0). A resolver
# may call yamx_is_scalar(text), the core's scalar check for the profile.
function _reject(code, message, at, path) {
  print code " line " (at ? at : NR) ": " message (path != "" ? " (at " path ")" : "") > _errors
  _failed = 1
  exit 1
}
# One leftmost match finds the last non-space: an attempt at a non-space
# stops at the next one, so the expected cost is linear (awk does not promise
# regex costs; measured with gawk, mawk and BusyBox). A substr loop is
# quadratic in awks whose substr costs the string length (BusyBox).
function _rtrim(text) {
  return match(text, /[^ ] *$/) ? substr(text, 1, RSTART) : ""
}
function _ltrim(text) {
  sub(/^ +/, "", text)
  return text
}
# String regexes spell / without a backslash: BusyBox awk reads \/ inside
# brackets as both a backslash and a slash.
function _validkey(key) {
  return key ~ "^[A-Za-z_$/][A-Za-z0-9_$./-]*$" && !(tolower(key) in _excluded)
}
# @balanced-begin
# UTF-8 is only for double-quoted scalars; keys, plain scalars and comments
# stay printable ASCII (#22).
function _ascii(text) {
  if (text ~ /[^ -~]/) _reject("E_CHARACTER", "UTF-8 only inside a double-quoted scalar")
}
# The text a double-quoted key can hold: no escapes, so no " or \ (#22).
function _quotedkeytext(key) {
  return key ~ /^[ -~]+$/ && !index(key, "\"") && !index(key, "\\")
}
# @balanced-end
# The key as generate writes it: bare when plain, in B double-quoted
# otherwise, and "" when it has no spelling.
function _writtenkey(key) {
  if (_validkey(key)) return key
# @balanced-begin
  if (_profile == "B" && _quotedkeytext(key)) return "\"" key "\""
# @balanced-end
  return ""
}
# Index just past the closing quote, or 0. A backslash consumes the next
# character; the group can never consume an unescaped quote, so the match is
# unique.
function _quotedend(text) {
  return match(text, /^"([^"\\]|\\.)*"/) ? RLENGTH + 1 : 0
}
function _isplain(text,    first, last) {
  if (text == "") return 0
  first = substr(text, 1, 1)
  last = substr(text, length(text), 1)
  if (index("?:,[]{}#&*!|>'\"%@` ", first)) return 0
  if (first == "-" && (length(text) == 1 || substr(text, 2, 1) == " ")) return 0
  return !index(text, ": ") && !index(text, " #") && last != ":" && last != " "
}
# Whether text is printable ASCII and accepted UTF-8 characters, the byte
# rule of the input check. A resolver may write bytes that never passed it.
# Removing every well-formed sequence must leave printable ASCII; a match of
# a refused character can then only start at a character boundary.
function _utf8text(text,    rest) {
  rest = text
  gsub(_utf8, "", rest)
  if (rest ~ /[^ -~]/) return 0
  return text !~ _c1 && !index(text, "\342\200\250") && !index(text, "\342\200\251") \
    && !index(text, "\357\273\277") && !index(text, "\357\277\276") && !index(text, "\357\277\277")
}
# Whether text is a string a typed record may hold: the characters the core
# accepts plus LF, TAB and CR (#22). The typed writer and yamx_json reject
# any other string with E_STRING.
function yamx_is_string(text) {
  gsub(/[\t\n\r]/, "", text)
  return _utf8text(text)
}
# The one scalar check: generate applies it to every written scalar, and
# resolvers use it to choose between plain and double-quoted.
function yamx_is_scalar(text) {
  if (text == "") return 0
  # UTF-8 only inside a B double-quoted scalar (#22).
  if (text ~ /[^ -~]/ && (_profile == "M" || substr(text, 1, 1) != "\"" || !_utf8text(text))) return 0
  if (_profile == "M") return text ~ /^"[^"\\]*"$/
  if (substr(text, 1, 1) == "\"") return _quotedend(text) == length(text) + 1
  return _isplain(text)
}
# The value text starts with a non-space character and has no trailing space.
function _lex(value,    end, hash, scalar) {
  if (substr(value, 1, 1) == "\"") {
    end = _quotedend(value)
    if (!end) _reject("E_SYNTAX", "missing closing double quote")
    if (end <= length(value) && substr(value, end) !~ /^ +#/)
      _reject("E_SYNTAX", "only a comment may follow a closing quote")
    return substr(value, 1, end - 1)
  }
  # A hash starts a comment only after a space; other hashes are scalar text.
  hash = index(value, " #")
  scalar = hash ? _rtrim(substr(value, 1, hash - 1)) : value
  if (substr(value, 1, 1) == "'") _reject("E_SYNTAX", "single-quoted scalars are unsupported")
  if (!_isplain(scalar)) _reject("E_SYNTAX", "unsupported plain scalar; double-quote it")
  return scalar
}
function _empty(text) {
  if (text ~ /^\{\}( +#.*)?$/) return "map"
  if (text ~ /^\[\]( +#.*)?$/) return "seq"
  return ""
}
# A child's path segment: its key, or its index in the parent sequence.
function _segment(depth, key) {
  return _types[depth - 1] == "seq" ? "[" _items[depth - 1] "]" : key
}
# The path of a new child at depth, built only for diagnostics.
function _path(depth, key,    out, d) {
  out = ""
  for (d = 1; d < depth; d++) out = out (out != "" && substr(_segs[d], 1, 1) != "[" ? "." : "") _segs[d]
  key = _segment(depth, key)
  return out (out != "" && substr(key, 1, 1) != "[" ? "." : "") key
}
# Record a node: its key for the duplicate sort, its path segment, and its id
# and kind by depth.
function _node(depth, kind, key, source) {
  if (depth > 0) {
    if (_types[depth - 1] == "map") print _ids[depth - 1] "\t" key "\t" source > _keys
    _segs[depth] = _segment(depth, key)
    _items[depth - 1]++
  }
  _count++
  _ids[depth] = _count
  _types[depth] = kind
  _items[depth] = 0
  _lastdepth = depth
}
function _emit(depth, kind, key, value, source) {
  _node(depth, kind, key, source)
  if (_op == "parse") printf "%d%s%s%s%s%s%s%s", depth, _sep, kind, _sep, key, _sep, value, _rs
}
function _leaf(depth, key, scalar,    value) {
  yamx_kind = "scalar"
  yamx_code = ""
  yamx_message = ""
  value = from_scalar(scalar)
  if (yamx_code != "") _reject(yamx_code, yamx_message, NR, _path(depth, key))
  # Records ending with LF cannot hold a value with LF, so parse refuses one (#22).
  if (_op == "parse" && _rs == "\n" && index(value, "\n"))
    _reject("E_RECORD", "a value holds LF; choose another --rs", NR, _path(depth, key))
  _emit(depth, yamx_kind, key, value, NR)
}
# Write the saved node once the next depth is known (-1 at the end): it
# decides whether a collection is empty.
function _flushsaved(nextdepth,    prefix, i, container, empty) {
  if (!_saved) return
  container = _savedkind == "map" || _savedkind == "seq"
  empty = container && nextdepth <= _saveddepth
  if (_saveddepth == 0 && !empty) return
  prefix = ""
  for (i = 1; i < _saveddepth; i++) prefix = prefix "  "
  if (_saveddepth) prefix = prefix (_savedkey != "" ? _savedkey ":" : "-")
  if (container && !empty) print prefix
  else if (container) print prefix (_saveddepth ? " " : "") (_savedkind == "map" ? "{}" : "[]")
  else print prefix " " _savedscalar
}
function _record(depth, kind, key, value,    container, scalar, written) {
  if (kind == "") _reject("E_SYNTAX", "expected a record kind")
  container = kind == "map" || kind == "seq"
  if (!_count) {
    if (depth != 0 || !container || key != "") _reject("E_SYNTAX", "expected one root collection")
    if (_profile == "M" && kind != "map") _reject("E_SYNTAX", "the YAM(M) root is a map")
  } else {
    if (depth == 0 || depth > _lastdepth + 1 || (_types[depth - 1] != "map" && _types[depth - 1] != "seq"))
      _reject("E_SYNTAX", "missing parent collection")
    if (_types[depth - 1] == "map") {
      written = _writtenkey(key)
      if (written == "") _reject("E_KEY", "unsupported key")
    } else if (key != "") _reject("E_KEY", "sequence items have no key")
    if (_profile == "M" && container) _reject("E_SYNTAX", "YAM(M) values are scalars")
  }
  scalar = ""
  if (container) {
    if (value != "") _reject("E_SYNTAX", "expected an empty value")
  } else {
    yamx_code = ""
    yamx_message = ""
    scalar = to_scalar(kind, value)
    if (yamx_code != "") _reject(yamx_code, yamx_message)
    if (!yamx_is_scalar(scalar)) _reject("E_SCALAR", "the resolver wrote an invalid scalar")
  }
  _node(depth, kind, key, NR)
  _flushsaved(depth)
  _saved = 1
  _saveddepth = depth
  _savedkind = kind
  _savedkey = written
  _savedscalar = scalar
}
BEGIN {
  # Well-formed multi-byte UTF-8 (Unicode table 3-7), and the C1 controls.
  _utf8 = "[\302-\337][\200-\277]|\340[\240-\277][\200-\277]|[\341-\354\356\357][\200-\277][\200-\277]|" \
    "\355[\200-\237][\200-\277]|\360[\220-\277][\200-\277][\200-\277]|" \
    "[\361-\363][\200-\277][\200-\277][\200-\277]|\364[\200-\217][\200-\277][\200-\277]"
  _c1 = "\302[\200-\237]"
  split("null true false yes no on off y n", _words, " ")
  for (_i in _words) _excluded[_words[_i]] = 1
  _sep = ENVIRON["YAMX_SEP"]
  _rs = ENVIRON["YAMX_RS"]
  # Records read in generate end with the terminator.
  if (_op == "generate") RS = _rs
  _keys = ENVIRON["YAMX_KEYS"]
  _errors = ENVIRON["YAMX_ERROR"]
}
# Records split at their first three separators; the value keeps any others.
_op == "generate" {
  _rest = $0
  for (_f = 1; _f <= 3; _f++) {
    _at = index(_rest, _sep)
    if (!_at) _reject("E_SYNTAX", "expected depth SEP kind SEP key SEP value")
    _field[_f] = substr(_rest, 1, _at - 1)
    _rest = substr(_rest, _at + 1)
  }
  if (_field[1] !~ /^(0|[1-9][0-9]*)$/) _reject("E_SYNTAX", "expected a decimal depth")
  if (length(_field[1]) > 2 || _field[1] + 0 > 32) _reject("E_DEPTH", "maximum depth is 32")
  _record(_field[1] + 0, _field[2], _field[3], _rest)
  next
}
# @minimal-begin
# YAM(M): a flat mapping of key: "..." lines, with no \ or " inside.
_profile == "M" {
  _colon = index($0, ":")
  _scalar = substr($0, _colon + 2)
  if (!_colon || substr($0, _colon + 1, 1) != " " || _scalar !~ /^"[^"\\]*"$/)
    _reject("E_SYNTAX", "expected key: \"value\" without \\ or \" inside")
  _key = substr($0, 1, _colon - 1)
  if (!_validkey(_key)) _reject("E_KEY", "unsupported key")
  if (!_count) _emit(0, "map", "", "", NR)
  _leaf(1, _key, _scalar)
  next
}
# @minimal-end
# @balanced-begin
# YAM(B): one pass over lines with the kinds of open collections by depth.
{
  _text = _rtrim($0)
  _body = _ltrim(_text)
  # Only a line with UTF-8 needs the checks of where it may appear (#22).
  _wide = _body ~ /[^ -~]/
  if (_body == "" || substr(_body, 1, 1) == "#") {
    if (_wide) _ascii(_body)
    next
  }
  _indent = length(_text) - length(_body)
  if (_indent % 2) _reject("E_SYNTAX", "expected two-space indentation")
  _depth = _indent / 2 + 1
  if (_depth > 32) _reject("E_DEPTH", "maximum depth is 32")
  _kind = (_body == "-" || substr(_body, 1, 2) == "- ") ? "seq" : "map"
  if (!_count) {
    if (_indent) _reject("E_SYNTAX", "root must start at column 1")
    _emptykind = _empty(_body)
    if (_emptykind != "") {
      _emit(0, _emptykind, "", "", NR)
      _rootempty = 1
      next
    }
    _emit(0, _kind, "", "", NR)
    _layout[0] = _kind
    _open = 0
  } else if (_rootempty) _reject("E_SYNTAX", "content after an empty root")
  if (_pending) {
    if (_depth != _pendingdepth + 1) _reject("E_SYNTAX", "expected an indented child collection")
    _emit(_pendingdepth, _kind, _pendingkey, "", _pendingline)
    _layout[_pendingdepth] = _kind
    _open = _pendingdepth
    _pending = 0
  } else if (_depth > _open + 1) _reject("E_SYNTAX", "unexpected indentation")
  _open = _depth - 1
  if (_layout[_open] != _kind) _reject("E_SYNTAX", "mixed collection kinds")
  _key = ""
  if (_kind == "seq") _value = _ltrim(substr(_body, 2))
  else {
    _quoted = substr(_body, 1, 1) == "\""
    if (_quoted) {
      # A quoted key ends at the next quote, which the colon must follow.
      _close = index(substr(_body, 2), "\"")
      _key = substr(_body, 2, _close - 1)
      _colon = _close + 2
      if (_wide && _close) _ascii(_key)
      if (!_close || substr(_body, _colon, 1) != ":" || !_quotedkeytext(_key))
        _reject("E_KEY", "unsupported quoted key")
      # Only a quoted key can hold the separator, which would split its record.
      if (_op == "parse" && index(_key, _sep)) _reject("E_RECORD", "a key holds the --sep byte; choose another --sep")
    } else {
      _colon = index(_body, ":")
      if (!_colon) _reject("E_SYNTAX", "expected key: value")
      _key = substr(_body, 1, _colon - 1)
      if (_wide) _ascii(_key)
    }
    _value = substr(_body, _colon + 1)
    if (_value != "" && substr(_value, 1, 1) != " ") _reject("E_SYNTAX", "expected a space after the colon")
    if (!_quoted && !_validkey(_key)) _reject("E_KEY", "unsupported key")
    _value = _ltrim(_value)
  }
  if (_wide) {
    # Everything after a closing quote, or the whole value, stays ASCII.
    _end = substr(_value, 1, 1) == "\"" ? _quotedend(_value) : 1
    if (_end) _ascii(substr(_value, _end))
  }
  if (_value == "" || substr(_value, 1, 1) == "#") {
    _pending = 1
    _pendingdepth = _depth
    _pendingkey = _key
    _pendingline = NR
    next
  }
  _emptykind = _empty(_value)
  if (_emptykind != "") _emit(_depth, _emptykind, _key, "", NR)
  else _leaf(_depth, _key, _lex(_value))
}
# @balanced-end
END {
  if (!_failed) {
    if (_pending) _reject("E_SYNTAX", "missing child collection", _pendingline)
    if (!_count) _reject("E_EMPTY", "expected a collection", 1)
    if (_op == "generate" && _profile == "M" && _count == 1) _reject("E_EMPTY", "expected at least one entry", 1)
    if (_op == "generate") _flushsaved(-1)
  }
}
EOF
}
