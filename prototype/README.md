# PROTOTYPE: a pure-shell YAM(B) core (throwaway)

Branch `prototype/pure-shell-core`, never merged. Question (composable-parsing
grilling, 2026-11-29): can one pure-shell core, with no awk, sort or od, replace
the awk one, with resolvers and visitors as shell functions in the caller's
shell? The decision it informs goes to an ADR on main.

## What it is

- `yamx.sh`: B's grammar, raw and typed resolvers as functions that set
  `yamx_kind`/`yamx_value` (or `yamx_code`/`yamx_message`), duplicate keys by
  `eval`-made variables named from encoded keys, and two visitors: records
  (in the CLI) and the shell-script visitor (`visit d kind 'key' 'i' 'value'`).
- Two passes: pass 1 in a subshell (one fork) checks everything, so its
  variables, `set -f` and `LC_ALL` vanish; pass 2 runs in the caller's shell
  only for an accepted document and calls the visitor per node.
- `yamx-cli.sh`: validate and parse over it, so the shared spec runs
  (`YAMX_DIR=prototype YAMX_PROFILE=B`). Out of scope: M, generate, JSON,
  user resolver files.
- `bench.mjs`: the B shapes of `scripts/benchmark.mjs` through both cores,
  checking identical records. `am-file.sh`: one AM catalog file parsed,
  translated to a script, and sourced.

## Results (myxps, 2026-11-29; single samples, machine load varied ~2x)

- **Spec agreement**: 225 shared examples pass in dash, Bash and BusyBox ash;
  the only in-scope failures are the 2 NUL examples, the agreed exception
  (Q17). zsh fails 5 more: malformed-UTF-8 structure (gap below). The other 85
  failures are out-of-scope generate/JSON/user-resolver examples.
- **Agreement with the awk core**: byte-identical records on every shape and
  size that finished, in all four shells.
- **Linear**: after the fixes below, every shape grows 2-5.5x per 4x input.
- **Speed at the full size (4000)**, pure over awk: from 0.8x (Bash, long
  single lines) to about 80x (zsh, typed escapes); structure-heavy `nested`
  6.6x (ash), 15x (dash), 42x (Bash), 72x (zsh).
- **AM `catalog/apps.yaml`** (788 KB, 26,879 nodes, typed): awk core 1.2-3.6
  s; pure visit 25 s (dash), 36 s (Bash), 30 s (ash), 121 s (zsh), about 1 ms
  per node in dash. Translating once costs the same as visiting; **sourcing
  the translated script takes 0.09 s (dash), 0.33 s (Bash), 0.13 s (ash),
  0.74 s (zsh)**: no parsing, 4-40x faster than even the awk core.
- **Size**: 405 code lines with the typed resolver, against 470 + 78 for the
  awk core and its resolver (which also hold M and generate).
- **Moving parts**: no external program in the core (the awk core runs od,
  awk, sort, cat, mkdir and rm with a private temporary directory and traps);
  one subshell fork per call.

## Quadratic traps found (each measured, each avoided above)

- A loop over each character (`${s#?}`): 36 s for 5,000 characters in dash.
- Removing a long literal prefix or suffix, `${x#"$long"}`/`${x%"$long"}`:
  quadratic in dash, Bash and ash (4-5 s at 40,000 characters), fine in zsh.
  Keys and values now come from `IFS` split fields instead.
- `${s%%"*}`/`${s#*"}` when the match is far: 4-45 s at 100,000 characters.
- Trailing trims `${x%"${x##*[! ]}"}` and `${x%"$last"*}`: quadratic in Bash
  and ash over long space runs; trims go through `IFS=' ' read`.
- A command substitution per key (`$(printf '%o')`) was a fork per node.
- zsh: `${s//pat/rep}` is quadratic (95 s at 400 KB).

What stays linear: `IFS` field splitting (1 MB in 0.04-0.06 s in every
shell), `case` with `*sub*` patterns, `read` per line (~10-25 us), `${x%%[! ]*}`
when the match is near, `eval`-made variables.

## Gaps

- **NUL** bytes vanish silently in dash, Bash and ash `read` (zsh keeps
  them): the documented precondition of Q17.
- **zsh UTF-8 structure**: zsh 5.9 does not split on high bytes in `IFS`, and
  its `${//}` is quadratic, so zsh gets only the substring checks (excluded and
  overlong sequences), not truncated or stray bytes.
- Per-node overhead dominates (about 0.3-1 ms per node in dash over both
  passes); not profiled yet.
- Not measured: GitHub runners, generate, M, JSON.

## Verdict for the ADR (Marek decides)

A pure-shell core is feasible: correct on the shared spec in dash, Bash and
ash, linear on every shape, no external programs, and smaller. It is 5-70x
slower than awk on structure, so it suits small documents, as AM's recipe
files are. For large data the translate-once, source-later visitor is the
strong result: AM's 788 KB catalog sources in 0.1-0.7 s, which answers Q20's
"if the shell parser turns out slow" with a route that needs no smaller files.
