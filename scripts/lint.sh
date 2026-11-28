#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# The local wrapper uses a memory-capped cgroup. CI runs in disposable runners.
if command -v shellcheck-capped >/dev/null 2>&1; then
  lint=shellcheck-capped
elif [ "${CI:-}" = true ]; then
  lint=shellcheck
else
  printf 'Install shellcheck-capped (see docs/quality.md); refusing unbounded local lint.\n' >&2
  exit 2
fi
# One pinned version: releases differ in what they flag (0.11.0 dropped an
# SC2015 that 0.10.0 reports). The fast CI job installs this release.
pinned=0.11.0
"$lint" --version | grep -qx "version: $pinned" || {
  printf 'ShellCheck %s required; found: %s\n' "$pinned" "$("$lint" --version | sed -n 's/^version: //p')" >&2
  exit 2
}
# ShellSpec is a DSL, not shell syntax; lint runnable scripts and hooks only.
# GHC's virtual-address reservation makes ulimit -v unsuitable. Bound the data
# segment instead, in addition to the local cgroup or container memory ceiling.
# These development limits are supported by our Linux dash/bash/zsh/ash runners.
# shellcheck disable=SC3045
(
  ulimit -d 524288
  ulimit -t 30
  timeout 30 "$lint" -s sh src/*.sh dist/minimal/*.sh dist/balanced/*.sh spec/spec_helper.sh scripts/*.sh hooks/*
)
for file in dist/minimal/*.mjs dist/balanced/*.mjs src/*.mjs scripts/*.mjs spec/*.mjs test/*.mjs site/*.mjs site/layouts/*.mjs; do
  node --check "$file"
done
