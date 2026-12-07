# PROTOTYPE, throwaway: ShellCheck over the code every rule table compiles
# to, which ShellCheck cannot see inside a heredoc. From the repo root:
#   sh prototype/sh-staged/lint-tables.sh
# The tables run inside the core's functions, so they get the core's own
# exemptions (see the top of src/yamx.sh).
# shellcheck shell=sh disable=SC2154,SC1091
set -f
cd prototype/sh-staged/src || exit 2
. ./yamx.sh
. ./yamx-typed.sh
. ./yamx-json.sh
if command -v shellcheck-capped > /dev/null 2>&1; then lint=shellcheck-capped; else lint=shellcheck; fi
{
  printf '# shellcheck shell=sh disable=SC2016,SC3043,SC2086,SC2034,SC2154,SC1003\n'
  for t in $shc_tables; do
    shc_get code "shc_code_$t"
    printf '%s() {\n%s\n}\n' "$t" "$code"
  done
} | "$lint" -f gcc -
