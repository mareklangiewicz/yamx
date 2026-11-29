#!/bin/sh
set -eu
# Source is mounted read-only; all test scratch and copied code stay disposable.
# Copy exactly the files the host gate sees: tracked plus untracked-but-not-ignored,
# with their working-tree content. A hand-written path list once missed AGENTS.md.
# The mount's owner differs from the container user under Docker, hence safe.directory.
# BusyBox tar has no --null, so Node copies the NUL-separated list. POSIX sh has no
# pipefail, so an empty list (git failed) fails the copy explicitly.
git -c safe.directory=/src -C /src ls-files -z --cached --others --exclude-standard | node -e '
const { cpSync, existsSync, readFileSync } = require("node:fs");
const paths = readFileSync(0, "utf8").split("\0").filter(Boolean);
if (!paths.length) throw new Error("git ls-files listed nothing under /src");
for (const path of paths)
  if (existsSync("/src/" + path)) cpSync("/src/" + path, "/work/" + path, { verbatimSymlinks: true });
'
ln -s /opt/dependencies/node_modules /work/node_modules
cd /work
apk info -v
# The deep steps. CI runs each as its own job, in parallel; --deep without a
# step runs them all, one at a time. test/deep-budget.test.mjs checks that the
# CI matrix lists exactly these steps and that each fits its job's timeout.
deep_steps='mutation-dash mutation-bash mutation-zsh mutation-js benchmark benchmark-distribution'
deep_step() {
  case "$1" in
    # YAMX_ONLY, from a manual dispatch, narrows the mutants (--only).
    mutation-dash) YAMX_SHELL=dash YAMX_LUA=lua5.1 node scripts/mutation.mjs --skip-js ${YAMX_ONLY:+--only "$YAMX_ONLY"} ;;
    mutation-bash) YAMX_SHELL=bash YAMX_LUA=luajit node scripts/mutation.mjs --skip-js ${YAMX_ONLY:+--only "$YAMX_ONLY"} ;;
    mutation-zsh) YAMX_SHELL=zsh YAMX_LUA=lua5.4 node scripts/mutation.mjs --skip-js ${YAMX_ONLY:+--only "$YAMX_ONLY"} ;;
    # JS mutants do not depend on the shell or Lua, so they run once.
    mutation-js) YAMX_SHELL=dash YAMX_LUA=lua5.1 node scripts/mutation.mjs --js-only ${YAMX_ONLY:+--only "$YAMX_ONLY"} ;;
    benchmark) node scripts/benchmark.mjs --full > /out/benchmark.jsonl ;;
    benchmark-distribution) node scripts/benchmark.mjs --full --distribution > /out/benchmark-distribution.jsonl ;;
    *) printf 'unknown deep step: %s (one of: %s)\n' "$1" "$deep_steps" >&2; exit 2 ;;
  esac
}
case "${1:-}" in
  --deep)
    if [ -n "${2:-}" ]; then deep_step "$2"; else for step in $deep_steps; do deep_step "$step"; done; fi
    exit 0
    ;;
  '') ;;
  *) printf 'usage: sh scripts/portability.sh [--deep [STEP]]\n' >&2; exit 2 ;;
esac
YAMX_GATE=alpine sh scripts/check.sh
# BusyBox ash + BusyBox od/awk/sort are an additional required environment.
YAMX_IMPL=shell YAMX_SHELL=/bin/ash "$SHELLSPEC" --format progress --skip-message quiet spec
