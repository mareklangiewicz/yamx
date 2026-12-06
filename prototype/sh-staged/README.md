# PROTOTYPE, throwaway: sh-staged.sh (docs/gemini-ideas.md)

**Question:** would the proposed `sh-staged.sh` layer (rule tables compiled
into `case` functions by one audited `eval`, plus a `set --` stack) make the
shell core smaller or simpler, without costing safety, portability or speed?

**Answer: no, not for the core. Keep the current code.** Only `shc_quote` and
the name check are sound, and the core already has the name check.

Files: `sh-staged.sh` is section 3.2 as proposed, unrepaired. `probe.sh`
tests it against the current `src/`. Run it from the repo root:

    dash prototype/sh-staged/probe.sh
    DATE=/usr/bin/date busybox ash prototype/sh-staged/probe.sh   # busybox date has no %N
    zsh -c 'emulate sh; . prototype/sh-staged/probe.sh'
    podman run --rm --network=none -v "$PWD":/w:ro,Z -w /w localhost/yamx-quality-alpine dash prototype/sh-staged/probe.sh

## Findings (myxps, 2026-12-06, N=20000)

1. **Safety primitives are fine.** `shc_set` and the compilers reject bad
   names, and `shc_quote` round-trips `'`, `$(...)`, backticks, `\`, LF and
   globs through `eval` in all five shells. The core already enforces the
   same rule ("a name built from data is checked right before its eval").
2. **The 4.1 indentation matcher accepts misaligned lines.** The arms run
   from the deepest level down, so `   a: 1` (three spaces) matches the
   two-space arm, and the leftover space lands in the key (`kv 1 [ a]`).
   The `' '* => return 1` arm comes too late to catch it. This happens in
   every shell.
3. **Rule tables bring back the bracket-escape bug from #31.** The 4.1 B
   dispatcher pattern `*:[\ ]*` accepts `a:\b` under Alpine's dash (musl),
   while glibc shells reject it. A rule table is pasted into code as written,
   so it doesn't remove the class of bug; it makes it easier to write.
4. **The 4.2 typed resolver disagrees with the real one on 17 of 33
   spellings.** For example, it reads `2024-01-01`, `1-2`, `-`, `-0` and
   `9007199254740992` as int, and `~`, `y`, `NULL`, `1.5` and `.x` as str. The
   real resolver (`src/yamx-typed.sh`) is already a single flat `case` plus
   a range check, so a compiled version saves nothing.
5. **Slower, not faster.** Depth from the compiled matcher against the
   core's `${#ind}` arithmetic: dash 165 vs 119 ms, Bash 910 vs 281, zsh 1073
   vs 224, BusyBox ash 274 vs 139. A `set --` stack against the core's
   per-depth variables: dash 146 vs 88, Bash 390 vs 257, zsh 511 vs 209,
   BusyBox ash 188 vs 109. Also, `scan_b` already uses `$@` for its `IFS`
   splits (`set -- ${body}x`), so a stack there would need saving and
   restoring around every split.
6. **Startup cost on every call:** compiling the profile takes 6 to 15 ms,
   paid by every `yamx_parse`, `yamx_validate` and `yamx_generate`.
7. **Little left to shrink.** `src/yamx.sh` is 1,062 lines. Profile
   dispatch already happens at assembly time, through the `@minimal`/
   `@balanced` markers in `scripts/distribute.mjs`, and indentation is about
   5 lines of `scan_b`. Most of the length is the linearity workarounds that
   `docs/quality.md` lists (dupcheck buckets, trims through `read`, chunked
   joins, TAB and separator handling, UTF-8 classes), and rule tables don't
   address them.

## What could still be useful

- `shc_compile_scanner` could tidy CLI argument loops elsewhere (it
  generalizes sh-argparse), but `yamx__main`'s loop is 10 lines.
- If a generic POSIX helper library is wanted, it belongs outside yamx.
  yamx's own `eval` rule is already written down, and its checks live next
  to each eval.
