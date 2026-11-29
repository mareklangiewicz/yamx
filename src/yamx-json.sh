# YAMX JSON export add-on (#26) for the shell core library. Source the core
# first, then this file, and export parse records:
#
#   . ./yamx.sh && . ./yamx-json.sh
#   yamx_parse --resolver ./yamx-typed.awk config.yaml > records
#   yamx_json [--sep C] [--rs C] records|-
#
# It serializes records, never document text (#20). It accepts the kinds str,
# int, bool and null (typed) and scalar (raw, exported as a string with its
# quotes), with exactly the typed value range. The core's generate checks the
# records first, so structure, keys, depth and duplicates are checked in one
# place, with the same codes and record lines. Output is atomic.

yamx_json() (
  LC_ALL=C
  export LC_ALL
  set +eu
  if ! command -v yamx__main >/dev/null 2>&1; then
    printf 'E_IO: source yamx.sh before yamx-json.sh\n' >&2
    exit 2
  fi
  sep='|'
  rs=$(printf '\nx')
  rs=${rs%x}
  while [ "$#" -gt 1 ]; do
    case $1 in
      --sep) sep=$2 ;;
      --rs) rs=$2 ;;
      --) shift; break ;;
      *) break ;;
    esac
    shift 2
  done
  usage() {
    printf 'usage: yamx_json [--sep C] [--rs C] FILE|-\n' >&2
    [ -z "$1" ] || printf '%s\n' "$1" >&2
    exit 2
  }
  [ "$#" -eq 1 ] || usage ''
  yamx__sep "$sep" || usage 'unsupported separator'
  yamx__rs "$rs" || usage 'unsupported record terminator'
  file=$1
  if [ "$file" != - ] && { [ ! -f "$file" ] || [ ! -r "$file" ]; }; then
    printf 'E_IO: expected a readable regular file or -\n' >&2
    exit 2
  fi
  umask 077
  workspace=$(yamx__workspace) || { printf 'E_IO: cannot create temporary directory\n' >&2; exit 2; }
  finish() {
    rm -rf "$workspace"
    exit "$1"
  }
  trap 'finish 2' HUP INT TERM PIPE
  fail_io() {
    printf 'E_IO: %s\n' "$1" >&2
    finish 2
  }
  # The records are read twice: checked, then exported.
  if [ "$file" = - ]; then
    cat > "$workspace/input" || fail_io 'cannot stage standard input'
    file=$workspace/input
  fi
  yamx__json_check > "$workspace/check.awk" || fail_io 'cannot stage the record check'
  yamx__main generate --sep "$sep" --rs "$rs" --resolver "$workspace/check.awk" "$file" > /dev/null || finish "$?"
  YAMX_SEP=$sep YAMX_RS=$rs awk "$(yamx__json_emit)" "$file" > "$workspace/output" || fail_io 'cannot export records'
  cat "$workspace/output" 2> /dev/null || fail_io 'cannot write output'
  finish 0
)

# The typed value range as a resolver for the core's generate checks: the
# same rules as yamx-typed.awk's to_scalar, plus raw scalar records. The YAML
# text is discarded, so every scalar is a placeholder that both profiles
# accept, as in toJSON and to_json: only the structure follows the profile.
yamx__json_check() {
  cat <<'EOF'
function json__reject(code, message) {
  yamx_code = code
  yamx_message = message
  return ""
}
function from_scalar(s) { return s }
function to_scalar(kind, value,    digits) {
  # Strings, and raw scalars exported as strings, hold the typed range (#22).
  if (kind == "str" || kind == "scalar") {
    if (!yamx_is_string(value))
      return json__reject("E_STRING", "strings hold LF, TAB, CR and the characters the core accepts")
  } else if (kind == "int") {
    if (value !~ /^(0|-?[1-9][0-9]*|-0)$/) return json__reject("E_VALUE", "expected a decimal integer")
    digits = substr(value, 1, 1) == "-" ? substr(value, 2) : value
    if (length(digits) > 16 || (length(digits) == 16 && (digits "") > "9007199254740991"))
      return json__reject("E_RANGE", "integers are limited to +-(2^53-1)")
  } else if (kind == "bool") {
    if (value != "true" && value != "false") return json__reject("E_VALUE", "expected true or false")
  } else if (kind == "null") {
    if (value != "") return json__reject("E_VALUE", "a null record has an empty value")
  } else return json__reject("E_VALUE", "exported records are str, int, bool, null or scalar")
  return "\"x\""
}
EOF
}

# Checked records to JSON, one line per record. A record is written once the
# next one's depth is known: it decides whether a collection is empty, how
# many collections close and whether a comma follows. Depth is at most 32.
yamx__json_emit() {
  cat <<'EOF'
# UTF-8 stays raw; " and \ and the LF, TAB and CR a string may hold are
# escaped (#22).
function quote(text) {
  gsub(/[\\"]/, "\\\\&", text)
  # The backslash goes in through \001 (no input byte): BusyBox drops the one
  # in a "\\t" replacement.
  gsub(/\n/, "\001n", text)
  gsub(/\t/, "\001t", text)
  gsub(/\r/, "\001r", text)
  gsub(/\001/, "\\", text)
  return "\"" text "\""
}
function indent(depth,    out) {
  out = ""
  while (depth-- > 0) out = out "  "
  return out
}
function flush(nextdepth, last,    container, children, value, line, d) {
  container = kind == "map" || kind == "seq"
  children = container && !last && nextdepth > depth
  if (kind == "map") value = children ? "{" : "{}"
  else if (kind == "seq") value = children ? "[" : "[]"
  else if (kind == "null") value = "null"
  else if (kind == "int") value = value_field == "-0" ? "0" : value_field
  else if (kind == "bool") value = value_field
  else value = quote(value_field)
  line = indent(depth) (key != "" ? quote(key) ": " : "") value
  if (children) {
    open[depth] = kind
    print line
    return
  }
  if (last) nextdepth = 0
  for (d = depth - 1; d >= nextdepth; d--) {
    print line
    line = indent(d) (open[d] == "map" ? "}" : "]")
  }
  print line (last ? "" : ",")
}
BEGIN {
  sep = ENVIRON["YAMX_SEP"]
  RS = ENVIRON["YAMX_RS"]
}
{
  rest = $0
  for (f = 1; f <= 3; f++) {
    at = index(rest, sep)
    field[f] = substr(rest, 1, at - 1)
    rest = substr(rest, at + 1)
  }
  if (NR > 1) flush(field[1] + 0, 0)
  depth = field[1] + 0
  kind = field[2]
  key = field[3]
  value_field = rest
}
END { flush(0, 1) }
EOF
}
