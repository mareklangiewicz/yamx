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
case "${1:-}" in
  --deep)
    # JS mutants do not depend on the shell or Lua, so only the first run has them.
    for shell in dash bash zsh; do
      case "$shell" in
        dash) lua=lua5.1 skip= ;;
        bash) lua=luajit skip=--skip-js ;;
        zsh) lua=lua5.4 skip=--skip-js ;;
      esac
      YAMX_SHELL=$shell YAMX_LUA=$lua node scripts/mutation.mjs ${skip:+"$skip"}
    done
    node scripts/benchmark.mjs --full > /out/benchmark.jsonl
    node scripts/benchmark.mjs --full --distribution >> /out/benchmark.jsonl
    exit 0
    ;;
  '') ;;
  *) printf 'usage: sh scripts/portability.sh [--deep]\n' >&2; exit 2 ;;
esac
YAMX_GATE=alpine sh scripts/check.sh
# BusyBox ash + BusyBox od/awk/sort are an additional required environment.
YAMX_IMPL=shell YAMX_SHELL=/bin/ash "$SHELLSPEC" --format progress --skip-message quiet spec
