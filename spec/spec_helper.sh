# shellcheck shell=sh
# Loaded by ShellSpec before every spec file (see .shellspec).
#
# The shared specification runs through the CLI under test: YAMX_IMPL selects
# yamx-cli.sh (under YAMX_SHELL), yamx-cli.mjs or yamx-cli.lua (under
# YAMX_LUA), in YAMX_DIR (default src). A standalone profile directory sets
# YAMX_PROFILE to its one profile, and the other profile's examples skip.

# yamx_cli ARGS...: run the CLI under test.
yamx_cli() {
  case ${YAMX_IMPL:-shell} in
    js) node "${YAMX_DIR:-src}/yamx-cli.mjs" "$@" ;;
    lua) "${YAMX_LUA:-lua5.1}" "${YAMX_DIR:-src}/yamx-cli.lua" "$@" ;;
    *) "${YAMX_SHELL:-sh}" "${YAMX_DIR:-src}/yamx-cli.sh" "$@" ;;
  esac
}
# cli_input OPERATION ARGS...: the CLI with standard input staged as FILE.
cli_input() {
  input="$SHELLSPEC_TMPBASE/cli-input"
  cat > "$input"
  operation=$1
  shift
  yamx_cli "$@" "$operation" "$input"
}
# For `Skip if`: true when the directory under test lacks a profile.
without_b() { [ "${YAMX_PROFILE:-}" = M ]; }
without_m() { [ "${YAMX_PROFILE:-}" = B ]; }
# For `Skip if`: true unless the shell library is under test.
not_shell() { [ "${YAMX_IMPL:-shell}" != shell ]; }
# library CODE ARGS...: run CODE in the shell under test with the library
# (and the JSON add-on) of YAMX_DIR sourced; ARGS are its positional parameters.
library() {
  code=$1
  shift
  # The inner shell expands $0 and CODE's own parameters.
  # shellcheck disable=SC2016
  "${YAMX_SHELL:-sh}" -c '. "$0/yamx.sh" && . "$0/yamx-json.sh" && '"$code" "${YAMX_DIR:-src}" "$@"
}
