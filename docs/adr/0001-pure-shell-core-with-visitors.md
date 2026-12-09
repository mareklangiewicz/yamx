---
status: accepted
---

# The shell core is pure shell, with resolvers and visitors as shell functions

The shell implementation's core uses shell builtins, including the widely
available extension `local`. It calls resolvers and visitors (GLOSSARY.md) as
shell functions in the caller's own shell. The tested interpreters are listed
in [Shell](../interfaces.md#shell-library). Marek chose it on 2026-11-30, after the
composable-parsing grilling (2026-11-29), for fewer moving parts and in-shell
composition: a visitor can fill Bash arrays or set variables, which no awk
stage can. It trades speed for that. A pure-shell parser was assumed hopeless
until measured: a loop over each character takes 36 s for 5,000 characters in
dash, but line-level `read`, `case` and `IFS` splitting are linear.

The evidence is the throwaway prototype on branch `prototype/pure-shell-core`
(`prototype/README.md` there, commit `1f61dc4`):

- It passed all 225 shared spec examples in scope (B, validate and parse) in
  dash, Bash and BusyBox ash, apart from the two NUL examples. Its records
  were byte-identical to the awk core's on every benchmark shape.
- Every shape grows linearly. Structure-heavy input runs 6.6x (ash) to 54x
  (zsh) slower than the awk core.
- AM's 788 KB `catalog/apps.yaml` visits in 5.7 s (dash), against 1.2 s with
  awk. Its translation by the shell-script visitor sources in 0.06 s.

## Considered options

- **Keep the awk core and add visitors** through a shell loop over its
  records. This is faster on large input, but keeps six external programs, a
  temporary directory and traps.
- **Ship both cores.** This doubles the shell maintenance (specs, mutation
  catalogue, benchmarks) for one language.

## Consequences

- **NUL is a documented precondition of the shell implementation.** dash,
  Bash and ash `read` drop a NUL silently, and only zsh keeps it, so no pure
  shell can see one. The shell implementation is the one exception to
  "reject malformed bytes", and the NUL specs run for JS and Lua only.
- **zsh checks UTF-8 structure only partly.** zsh 5.9 does not split on high
  bytes in `IFS`, and its `${//}` is quadratic. Under zsh, excluded and
  overlong sequences are rejected, but truncated sequences and stray
  continuation bytes are not. This stays an open gap.
- **Shell code avoids the measured quadratic forms:**
  - removing a long literal prefix or suffix (`${x#"$long"}`);
  - `${s%%"*}` or `${s#*"}` when the match is far away;
  - trailing trims via `##*[! ]` or `%"$last"*`;
  - one `$(...)` per node;
  - in dash and ash, a variable table that keeps growing: every variable
    access slows, 45x at 27,000 variables.
- **`eval` takes only three forms.** Only text yamx generates is spliced into
  code. Data passes by name (`\$var`) or inside single quotes with `'` written
  `'\''`. A name built from data is checked against `[A-Za-z0-9_]` right
  before its `eval`. The shell needs no trusted-data precondition beyond NUL.
- **Large data has a fast route:** translate it once with the shell-script
  visitor, then source the result. AM can take this route for its catalog
  instead of preparing smaller files.
- **The resolver interface changes.** A shell resolver is a function that
  sets `yamx_kind` and `yamx_value`, not an awk file. The shell CLI's
  `--resolver PATH` changes with it.
