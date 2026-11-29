# PROTOTYPE: a pure-shell YAM(B) core (throwaway)

Branch `prototype/pure-shell-core`, never merged. Question (composable-parsing
grilling, 2026-11-29): can one pure-shell core, with no awk, sort or od, replace
the awk one, with resolvers and visitors as shell functions in the caller's
shell? The decision it informs goes to an ADR on main.

## What it is

- `yamx.sh`: B's grammar, raw and typed resolvers as functions that set
  `yamx_kind`/`yamx_value` (or `yamx_code`/`yamx_message`), duplicate keys in
  a few LF-list buckets per open mapping, and two visitors: records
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
  6.6x (ash), 13.5x (dash), 47x (Bash), 54x (zsh) after the bucketed
  duplicate check.
- **AM `catalog/apps.yaml`** (788 KB, 26,879 nodes, typed): awk core 1.2-3.6
  s; pure visit 5.7 s (dash), 22 s (Bash), 8.7 s (ash), 28 s (zsh), first
  25, 36, 30 and 121 s before the duplicate check was rebuilt. Translating
  once costs the same as visiting; **sourcing the translated script takes
  0.06 s (dash), 0.21 s (Bash), 0.10 s (ash), 0.55 s (zsh)**: no parsing,
  faster than even the awk core.
- **Escaping**: the shell-script visitor writes `'` as `'\''`; quotes,
  backslashes, `$HOME`, `$(id)`, backticks and quote runs round-trip exactly
  in all four shells, and none of them runs.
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
- **Many variables**: dash and BusyBox ash slow down on every variable access
  as their variable table grows: 26,000 iterations of `a=$b` take 0.07 s,
  then 3.2 s with 27,000 extra variables (45x); Bash and zsh barely change.
  One variable per key made the duplicate check 83% of pass 1 on apps.yaml.
  Buckets per open mapping, unset when it closes, keep the count small.
- `IFS` whitespace collapses runs, so splitting on a space is not injective:
  the first encoder named `"a b"` and `"a  b"` alike (a false duplicate no
  shared example covers). Buckets compare whole keys instead.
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
- Per-node overhead: about 0.2 ms per node in dash on apps.yaml over both
  passes; Bash stays 4x slower than dash and is not profiled yet.
- Crafted keys that share one fast name (`"a b"`, `"a  b"`, `"a   b"` ...)
  grow one bucket, so checking them is quadratic in that bucket's size.
- Not measured: GitHub runners, generate, M, JSON.

## Verdict for the ADR (Marek decides)

A pure-shell core is feasible: correct on the shared spec in dash, Bash and
ash, linear on every shape, no external programs, and smaller. It is 5-70x
slower than awk on structure in dash and ash (40-55x in Bash and zsh), so
it suits small documents, as AM's recipe files are. For large data the translate-once, source-later visitor is the
strong result: AM's 788 KB catalog sources in 0.1-0.7 s, which answers Q20's
"if the shell parser turns out slow" with a route that needs no smaller files.
