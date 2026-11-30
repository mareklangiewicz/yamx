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
# For `Skip if`: true when the shell library is under test. No pure shell
# can see a NUL byte (ADR 0001), so NUL examples run for JS and Lua only.
is_shell() { [ "${YAMX_IMPL:-shell}" = shell ]; }
# For `Skip if`: true under the shell implementation in zsh, which checks
# UTF-8 structure only partly: zsh 5.9 does not split on high bytes in IFS,
# so truncated sequences and stray continuation bytes pass (ADR 0001, an
# open gap). Excluded and overlong sequences are still rejected.
zsh_utf8_gap() {
  [ "${YAMX_IMPL:-shell}" = shell ] || return 1
  case ${YAMX_SHELL:-sh} in *zsh) return 0 ;; esac
  return 1
}
# library CODE ARGS...: run CODE in the shell under test with the library and
# its add-ons (typed, JSON) of YAMX_DIR sourced; ARGS are its positional parameters.
library() {
  code=$1
  shift
  # The inner shell expands $0 and CODE's own parameters.
  # shellcheck disable=SC2016
  "${YAMX_SHELL:-sh}" -c '. "$0/yamx.sh" && . "$0/yamx-typed.sh" && . "$0/yamx-json.sh" && '"$code" "${YAMX_DIR:-src}" "$@"
}
