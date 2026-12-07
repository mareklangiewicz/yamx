# PROTOTYPE, throwaway: sh-staged, rule tables for the shell core

**Question:** can staged rule tables (docs/gemini-ideas.md) make the shell
core easier to read, with the grammar separated from the mechanics, at no
cost to safety, portability or speed?

**Answer: yes, with the design below (v2).** The proposal as Gemini wrote
it (v1, commit `6dc4536`) failed for reasons of detail, not of the idea:
its rules were shell strings needing a second layer of quoting, it put the
abstraction where arithmetic is faster (indentation, the `$@` stack), and it
had no guard against the #31 bracket escapes. Its sample tables were also
wrong (misaligned indentation accepted; 17 of 33 typed spellings misread).

v2 passes the whole shared spec suite (377 examples) in dash, Bash, zsh
and Alpine's dash, with byte-identical output on AM's catalog, and costs
3–9% on that catalog.

## Layout

- `sh-staged.sh`: the library, about 170 lines, no yamx names. Reusable as is.
- `src/`: the four shell files of `src/`, with the grammar as rule tables.
  `src/yamx.sh` holds a copy of the library between `@staged-begin` and
  `@staged-end`, as `scripts/distribute.mjs` would inline it.
- `lint-tables.sh`: ShellCheck over the code every table compiles to.
- `claims.sh`: the cost claims below, executable per shell (see
  [Executable claims](#executable-claims-2026-12-07)).
- `probe.sh`: checks the library itself (names, quoting, lint, order,
  `shc_show`, the argument scanner).

Run:

    dash prototype/sh-staged/probe.sh          # also bash, busybox ash; zsh: zsh -c 'emulate sh; . prototype/sh-staged/probe.sh'
    YAMX_DIR=prototype/sh-staged/src YAMX_IMPL=shell YAMX_SHELL=dash shellspec --format progress spec
    sh -c '. prototype/sh-staged/src/yamx.sh; . prototype/sh-staged/src/yamx-typed.sh; shc_show yamx_typed_from_scalar'
    sh prototype/sh-staged/claims.sh            # idle machine, a few minutes; or name shells

## The design (v2)

### A rule table is a quoted heredoc

    shc_matcher yamx_typed_from_scalar '$1' <<'RULES'
    '"'*            => yamx__typed_quoted "$1"
    null            => yamx_kind=null yamx_value=
    true | false    => yamx_kind=bool yamx_value=$1
    -0              => yamx__typed_reject E_RANGE '-0 is not an integer in every reader'
    [A-Za-z_/]*     => yamx__typed_word "$1"
    *               => yamx__typed_number "$1"
    RULES

- One rule per line, `PATTERN => ACTION`. The first match wins, as in
  `case`. `#` lines and blank lines are skipped, so a table carries its
  own comments.
- PATTERN and ACTION are written exactly as they would be in code. The
  quoted heredoc (`<<'RULES'`) means no second quoting layer: that was v1's
  main readability problem (`"\"*\" => ..."`).
- An ACTION is one line. Anything longer is a named helper, so a table
  reads as a list of decisions and the helpers hold the mechanics.
- Byte classes stay in variables (`[$yamx__keyfirst]*`), which expand when
  the case runs, as in the current core.

### The library enforces the rules the core used to only document

- **Lint at compile time:** a backslash outside quotes in a PATTERN is
  refused with the rule's number (`quote the literal`). That closes the
  #31 class of bug (musl's dash reads `[\ ]` as a backslash too) for every
  table, rather than relying on review.
- **Trust boundary:** three one-line evals (set, get and define by name),
  each behind `shc_name`. Tables are program text, never input data.
- **Malformed rules fail loudly** when the file is sourced
  (`t rule 1: expected PATTERN => ACTION`).

### Users can read the rules

`shc_show NAME` prints a table and the code made from it. A CLI could
expose `yamx rules` the same way, and the docs could quote the tables
instead of restating them in prose.

### API (`sh-staged.sh`)

| Function | Purpose |
|---|---|
| `shc_name S` | whether S is a shell name (guards every eval) |
| `shc_set NAME VALUE`, `shc_get OUT NAME` | assign and read by name |
| `shc_quote OUT TEXT` | single-quote a literal for splicing into code |
| `shc_rules NAME SUBJECT < table` | the `case` text in `shc_out`, to splice into a larger function |
| `shc_define NAME BODY` | define a function from generated text |
| `shc_matcher NAME SUBJECT < table` | `shc_rules` + `shc_define`: the common case |
| `shc_splice NAME < code` | define a function whose `@rules` line is the last `shc_rules` case (round 4) |
| `shc_show NAME` | print the table and the generated code |
| `shc_tables` | the names of all tables, for linting (round 4) |

v1's `shc_repeat` and `shc_compile_scanner` are gone. Splicing covers the
scanner: `probe.sh` builds an argument parser from a five-rule table and a
three-line loop.

### What goes into a table, and what stays code

Tables hold **decisions**: which shape a line, a key, a scalar or a record
kind has, and which verdict or handler follows. Code keeps the
**mechanics**: the read loop, indentation arithmetic, per-depth variables,
`IFS` splits, chunked joins, UTF-8 checks. Those exist for linear cost
(docs/quality.md), and in v1 the table versions were 1.4–4.8x slower.

The prototype's seven tables:

| Table | Replaces | Gain |
|---|---|---|
| `yamx__reserved` | the reserved-word list, written twice before (core keys, typed strings) | one source of truth |
| `yamx__isplain` | plain-scalar rule | reads as a list |
| `yamx__plainkey` | plain-key rule | uses `yamx__reserved` |
| `yamx__lex` | inline value shapes in `yamx__lex` | three named helpers |
| `yamx__entry` | the key/value split inside `scan_b` | `scan_b` 138 → 93 lines |
| `yamx_typed_from_scalar` | the typed read rules | the spelling table above |
| `yamx__typed_decimal`, `yamx_typed_to_scalar` | integer form, write rules per kind | int form is a 3-rule table |

## Evidence (myxps, 2026-12-06)

- **Shared suite, `YAMX_DIR=prototype/sh-staged/src`:** 377 examples, 0
  failures in dash, Bash and zsh (zsh's 10 skips are the same as `src/`'s),
  and in Alpine's dash (podman, `localhost/yamx-quality-alpine`). It caught
  one bug in the first run: the integer table accepted an empty value.
- **AM `catalog/apps.yaml`**, typed (1.77 MB), one run each, ms:

  | | src validate | v2 validate | src parse | v2 parse |
  |---|---|---|---|---|
  | dash | 7002 | 7656 (+9%) | 12552 | 12907 (+3%) |
  | Bash | 27003 | 28482 (+5%) | 48175 | 50801 (+5%) |

  dash parse output is byte-identical (48,131 records). zsh wasn't run on
  the catalog. (The handoff's 3.8 s for dash validate isn't comparable: a
  different load or catalog.)
- **Startup**, 50 runs on a one-line file, ms each: dash 21 vs 21, Bash 34
  vs 41, zsh 44 vs 41. Compiling the tables costs little.
- **ShellCheck** (pinned, through `shellcheck-capped`) is clean on the
  library, both prototype sources and the probe.

## Round 3: size caps replace the machinery (Marek, 2026-12-06)

Marek chose caps over the no-quadratic rule: **lines are at most 1,024
bytes** (YAML's own key limit, 12x AM's longest line) and **records at most
2,048** (they also hold depth and kind). Over either is the new code
`E_LENGTH`, in validate, parse and generate; generate also refuses to write
a longer line. Within the caps the core uses the plain parameter expansions
`docs/quality.md` had banned as quadratic, so this machinery is gone:

| Was | Now |
|---|---|
| trims through `read`, the 64-space escape hatch | `${1%"${1##*[! ]}"}` and its mirror |
| chunked joins (`yamx__cat`, 4 KiB buffers) | plain concatenation |
| closing quote by `IFS` split + backslash-run counting split | cut at each `"`, count the run by trimming it |
| TAB/`\001`/doubled-TAB swaps, `${s//}` detection, `swaplf` | one `yamx__replace` loop, five calls |
| record fields by `IFS` split, three TAB variants per shell | four cuts, any separator |
| `#` comment split | `${1%%' #'*}` |
| adaptive duplicate buckets (coarse, then fine past 32) | always fine buckets |
| typed decode by backslash split | a loop over backslashes plus an escape table |

Character loops are still kept off the main path: one costs about 2 ms on
a 128-byte line in dash and Bash.

**Result:** the core is 925 lines against 1,062 without the inlined
library: 738 lines of code against 852, and 19 evals against 28.

**Evidence:**
- Shared suite with 5 new cap examples: 382 pass in dash, Bash, zsh and
  Alpine's dash. Against the current `src/` the cap examples fail, as they
  should (3 of them).
- AM's catalog, typed validate: dash 7.4 → 11.1 s (+50%), Bash 28.1 →
  33.9 s (+20%), mostly the fine buckets; parse output is still
  byte-identical. *Corrected 2026-12-07 ([GitHub runs](#github-runs-and-corrected-assumptions-2026-12-07)):
  all of it is the fine buckets, in every shell, through the number of
  variables they create; round 3 with main's adaptive buckets runs within
  3–12% of `src/` on the catalog.*
- Hostile lines near the cap, 200 lines, validate, current → simplified:

  | | backslash runs | escaped quotes | trailing spaces | `\n` escapes | 16,000 numbered keys |
  |---|---|---|---|---|---|
  | dash | 1.3 → 2.1 s | 1.9 → 1.7 | 0.3 → 1.1 | 0.6 → 1.0 | 2.2 → 2.2 |
  | Bash | 4.2 → 5.8 | 7.3 → 5.9 | 0.3 → 2.3 | 1.9 → 4.0 | 8.9 → 10.9 |
  | zsh | 7.3 → 14.3 | 12.2 → 12.7 | 0.6 → 0.4 | 3.8 → 7.0 | 13.3 → 15.3 |

  The worst is about 70 ms a line, so cost still grows linearly with the
  document, with a larger constant.

**Not done yet (needed to adopt):** the caps in JS and Lua, so all three
implementations accept the same documents; the shared suite for JS and Lua;
`docs/minimal.md`, `docs/balanced.md`, `docs/interfaces.md` (`E_LENGTH`) and
`docs/quality.md` (the banned-forms list becomes "only within the caps");
`scripts/benchmark.mjs` workloads beyond the caps. Next simplifications:
one table-driven scanner for M and B, and generate's checks as tables.

## Round 4: sh-staged everywhere it fits (2026-12-07)

Scope: more simplification through the library, prototype and shell only.

**Library** (`sh-staged.sh`, 137 → 167 lines):
- `shc_splice NAME`: a function written as a quoted heredoc, where a line
  `@rules` stands for the last `shc_rules` case, indented to match. Splicing
  now needs no escapes (v2's example used `\$#` inside a double-quoted
  string).
- `shc_tables`: every table's name, for the lint step below.
- `shc_set`/`shc_get` repeat `shc_name`'s case instead of calling it: in
  Bash the call costs about five times the check (micro-benchmark: 16 µs
  against 3 µs).

**Core and add-ons:**

| Was | Now |
|---|---|
| `scan_m` and `scan_b`, each with its own read loop and line checks | one `yamx__lines` loop (bytes, final LF, line cap) calling a per-profile line handler; B's state lives in `scan_B`'s locals, which the handler sees |
| `scan_m`: `IFS=:` split and three checks | `yamx__mline`, a 3-rule table on the text after the first colon, then the key; same codes (an indented M line is still `E_KEY`) |
| `yamx__emptykind`, 12 lines of trims | a 4-rule table that strips a comment and asks again |
| `yamx_is_scalar`, one function with profile branches | `yamx__scalar_M` and `yamx__scalar_B`, a table each, inside the profile markers |
| `yamx__sep`, `yamx__rs` | tables (their zsh `emulate` lines went too: only `yamx__main` calls them now) |
| three option loops (`yamx__main`, the CLI, `yamx_json`) | one `yamx__options`, a table spliced into a loop; the CLI leaves profile, separator and terminator checks to the operation, which reports them with the CLI's synopsis (`yamx__usage`) |
| generate's depth checks and root/parent kind rules | `yamx__gdepth` and `yamx__gkind` (subject `PLACE:PROFILE:KIND`) |
| 16 evals in the core and 4 in `yamx-json.sh` | none: every per-depth variable goes through `shc_set`/`shc_get`, so the library's three evals are the only ones, each behind a name check |
| ShellCheck cannot see table actions | `lint-tables.sh` runs ShellCheck over the code of all 19 tables, with the core's exemptions; a planted `[ $1 == x ] && cd $2` fails it (SC3014, SC2164) |

**Size:** code lines (no comments or blanks, inlined library excluded),
round 3 → 4: core 738 → 722, JSON 102 → 94, CLI 65 → 51, typed 92 → 92.
Tables: 7 → 19. Evals outside the library: 20 → 0.

**Evidence:**
- Shared suite: 382 pass in dash, Bash, zsh (10 skips, as in `src/`) and
  Alpine's dash. `probe.sh` passes in dash, Bash, BusyBox ash, zsh and
  Alpine. ShellCheck is clean on every file and on `lint-tables.sh`'s output.
- AM's catalog, typed parse: output byte-identical to `src/` (48,131
  records) for round 3, round 4 and r4h below, in dash and Bash.

**Benchmark (myxps, idle, 2026-12-07):** one run at a time, typed resolver,
the library sourced directly. Seconds; the minimum of two runs, except parse
(one run) and startup (50 runs in total). `src` is `main`'s `src/`; r4h is
round 4 with `eval` put back in `yamx__node`, `yamx__dupcheck`,
`yamx__close`, `yamx__segment` and `yamx__path`.

| Workload | Shell | src | round 3 | round 4 | r4h |
|---|---|---|---|---|---|
| AM catalog validate (1.77 MB) | dash | 7.09 | 10.00 | 17.91 | 15.91 |
| | Bash | 25.89 | 31.35 | 44.42 | 42.32 |
| | zsh | 35.90 | 77.54 | 125.49 | 94.77 |
| AM catalog parse | dash | 12.61 | 15.85 | 24.34 | 21.80 |
| | Bash | 45.77 | 52.27 | 72.54 | 68.39 |
| 16,000 numbered keys | dash | 2.17 | 1.98 | 3.08 | 2.59 |
| | Bash | 8.69 | 8.28 | 11.49 | 10.63 |
| | zsh | 11.69 | 13.76 | 18.41 | 15.59 |
| 200 near-cap lines: backslash runs | dash | 1.09 | 1.63 | 1.70 | 1.64 |
| | Bash | 3.60 | 4.81 | 5.27 | 5.16 |
| | zsh | 6.22 | 11.73 | 11.94 | 12.15 |
| escaped quotes | dash | 1.74 | 1.57 | 1.61 | 1.64 |
| | Bash | 6.93 | 5.60 | 5.66 | 5.81 |
| | zsh | 9.67 | 11.17 | 11.20 | 11.03 |
| trailing spaces | dash | 0.31 | 0.99 | 1.04 | 1.01 |
| | Bash | 0.28 | 2.07 | 2.15 | 2.05 |
| | zsh | 0.49 | 0.32 | 0.38 | 0.35 |
| `\n` escapes | dash | 0.57 | 0.95 | 0.99 | 1.01 |
| | Bash | 1.70 | 2.75 | 3.01 | 2.88 |
| | zsh | 3.12 | 5.91 | 6.17 | 6.08 |
| startup, 50 runs | dash | 0.93 | 0.83 | 1.07 | 1.06 |
| | Bash | 1.78 | 1.99 | 2.48 | 2.37 |
| | zsh | 1.38 | 1.89 | 2.38 | 2.37 |

The hostile lines (about 970 bytes each) cost the same in rounds 3 and 4:
the work is per byte, inside one line. Round 4's cost is per line and per
node, so it shows on the catalog and the numbered keys: on the catalog,
+79% dash, +42% Bash and +62% zsh over round 3, and 2.5x, 1.7x and 3.5x
over `src/`.

*Superseded by [GitHub runs](#github-runs-and-corrected-assumptions-2026-12-07):
the split below was measured on top of round 3's fine buckets, which make
every call and local dearer; round 4's own cost is +19–25%.*

**Where round 4's cost goes** (catalog validate, one run each, a later
session; round 4 is r4, and "r3 hot path" is round 3's own `yamx__dupcheck`,
`yamx__close`, `yamx__path`, `yamx__segment` and `yamx__node` sourced over it):

| Shell | round 3 | r4 | r4 + r3 hot path | r4 + r3 hot path + r3 B loop |
|---|---|---|---|---|
| dash | 10.7 | 19.8 | 14.0 | 10.7 |
| Bash | 32.9 | 46.6 | 37.4 | 32.3 |
| zsh | 79.7 | 125–135 | 85.5 | 77.2 |

So all of round 4's cost is in two changes, and every new table costs
nothing measurable: the eval-free hot path (dash 5.8 s, Bash 9.2 s, zsh
about 45 s: each `shc_set`/`shc_get` is a call plus an `eval`, where round 3
often set two variables in one `eval`), and the per-line handler (dash 3.3 s,
Bash 4.5 s, zsh about 6 s). Unsetting the `shc_code_*`/`shc_table_*`
variables, or adding round 4's extra 23 variables and 9 functions to round 3,
moves dash by at most 1 s.

**dash and ash: fresh locals are the handler's cost.** Measured, not checked
in dash's source: a `local` that creates a variable no caller has (a "fresh"
local) costs far more than one that shadows an existing variable, once real
work runs under it. `yamx__bline` with fresh locals: 16.5 s; the same handler
when `yamx__scan_B` has already declared those names: 12.9 s, slightly
faster than round 3's inline loop (13.2 s). Not from the call itself (an
empty function with the same 11 locals, 0.3–0.8 s), nor the count (11 locals
of which 4 are fresh dummies: 13.8 s), nor page faults, nor glibc's tcache
(`tcache_count=16`: no change). The same holds in every version: setting
every name that any `local` declares to empty before the operation starts
gives, on catalog validate:

| | src | round 3 | round 4 |
|---|---|---|---|
| dash | 7.18 → 6.25 (−13%) | 10.51 → 7.71 (−27%) | 19.81 → 14.39 (−27%) |
| BusyBox ash | 10.29 → 9.35 (−9%) | | 31.38 → 25.56 (−19%) |
| Bash | 27.41 → 27.16 | | 47.53 → 47.69 |
| zsh | 40.62 → 38.93 | | 134.77 → 134.73 |

Not yet run through the suite: dash's `local x` keeps the outer value, so
pre-declared names must start empty, and code must not tell unset from
empty for them. The cheapest form for round 4 alone is one line: declare
the handler's names in `yamx__scan_B`. The general form is one list of
names set empty in `yamx__main`.

**Decision for Marek:** *superseded, see
[GitHub runs](#github-runs-and-corrected-assumptions-2026-12-07): the
buckets are the decision; round 4's own cost is +19–25%.*

**Not done:** `yamx__writtenkey` stays code: its two rules don't form a
table. `yamx-json.sh`'s typed range repeats `yamx-typed.sh`'s writers;
sharing them would make the JSON add-on need the typed file. Multi-line
actions are still helpers.

## Executable claims (2026-12-07)

`claims.sh` turns this round's learnings into checks with thresholds, so a
shell update that changes them fails instead of silently invalidating the
numbers above. Each claim alternates its variants three times, keeps the
fastest run of each, and reports UNSTABLE rather than PASS or FAIL when
runs of one variant spread by more than 25% (or 20 ms): a loaded machine
cannot pass for evidence. Exit status: 1 for a failed claim, 3 for an
unstable one, 0 otherwise. The ranges below are from four runs on myxps
(2026-12-07), about 4.5 minutes each for all four shells.

| Claim | dash | ash | Bash | zsh |
|---|---|---|---|---|
| 1. a table costs what the same hand-written `case` does (≤ 120%) | 97–106% | 98% | 97–99% | 101–104% |
| 2. `shc_set`/`shc_get`'s name check costs less than the call (< 200%) | 113–124% | 124–127% | 138–144% | 114–118% |
| 2. a set/get call costs more than the `eval` it wraps (> 115%) | | | 140–145% | 155–161% |
| 3. with 20,000 variables, locals get dearer (dash, ash, zsh: > 300%; Bash: < 150%) | 17–26x | 20–23x | 82–99% | 5.2–6.2x |
| 3. a fresh local costs more with 20,000 variables (dash, ash: > 125%; Bash, zsh: ≤ 115%) | 216–235% | 144–151% | 90–105% | 96–103% |
| 4. the core with no fresh locals (dash, ash: > 105% faster; Bash, zsh: ≤ 108%) | 118–121% | 113–115% | 98–100% | 96–101% |
| 4. the core without the name check (≤ 115%) | 103–106% | 102–104% | 105–108% | 100–107% |

Claim 3 is the mechanism under round 4's handler cost, found by shrinking
it: stubbing the duplicate check removes most of the fresh-locals gap
(13% → 2% on 5,000 entries), because its buckets are thousands of global
variables. In dash, ash and zsh, every `local` costs more the more
variables the shell holds; in dash and ash a fresh one costs about twice
as much again. An empty micro-benchmark has no such variables, which is
why one put the per-line handler at almost nothing. The lesson for the
core: the duplicate buckets' variable count is a cost to every function
call, not only to the duplicate check (`prototype/pure-shell-core` saw the
same, 45x at 27,000 variables).

| 5. on the same document, always-fine duplicate buckets cost more than main's adaptive ones (dash, ash, zsh: > 130%; Bash: > 115%) | 170% | 181% | 125% | 175% |

Claims 4 and 5 run on 4,000 keys that vary in first letter, length and
ending, as the catalog's do. The first version used keys alike (`app-1`,
`app-2`...), which fill few duplicate buckets either way: on it, claim 5
showed nothing (96–122%) at any size up to 16,000 keys. `CLAIMS='4 5'`
runs a subset. Claim 5's numbers are from one local run.

Formerly not covered, now checked on GitHub: the suite with every name
pre-declared (variant `r4-nofresh`, passes in dash, Bash, zsh, Alpine's
dash and BusyBox ash), and BusyBox `date` (timing.sh falls back to
`/proc/uptime`).

## GitHub runs and corrected assumptions (2026-12-07)

`.github/workflows/sh-staged.yml` runs on every push to this branch, one
runner per job, so jobs never share a CPU: lint (pinned ShellCheck, the
table lint, the probe in four shells); the shared suite for `r4`,
`r4-nofresh` and `r4-adaptive` in dash, Bash and zsh; Alpine (the suite for
each variant in musl dash and BusyBox ash, the probe, the claims); the
claims and `bench.sh` on one runner per shell, with AM's catalog pinned to
commit `4042d5d`. A run takes about 20 minutes, most of it zsh's bench.

`variants.sh` builds the implementations compared: `src` (main's),
`r3` (from history), `r4`, `r4-nofresh` (every local's name set empty when an
operation starts), and `r4-adaptive` and `r3-adaptive` (main's adaptive
duplicate buckets, coarse and then fine past 32 keys, in place of round
3's always-fine ones).

**Run 47843527059** (commit b1c0727), all 19 jobs green, every variant's
catalog parse byte-identical. Catalog typed validate, fastest of two, s:

| Shell | src | r3 | r4 | r4-nofresh | r4-adaptive | r3-adaptive |
|---|---|---|---|---|---|---|
| dash | 3.52 | 5.39 | 10.27 | 5.95 | 4.58 | 3.70 |
| Bash | 19.56 | 25.96 | 35.52 | 35.55 | 25.12 | 20.06 |
| BusyBox ash | 5.14 | 7.47 | 16.78 | 12.81 | 6.47 | 5.42 |
| zsh | 28.52 | 45.63 | 81.69 | 81.34 | 39.93 | 31.87 |

The artifacts hold the other workloads (catalog parse, numbered keys, the
hostile lines, startup).

**Run 47852296294** (commit e915bc9), all 19 jobs green, every claim
PASS in every shell (claim 5: dash 185%, ash 192%, Bash 128%, zsh 169%;
Alpine dash 145%, ash 205%). Runners differ: zsh validated the catalog
with `src` in 13.7 s here and 28.5 s in the run above. Compare ratios
within one run, never seconds across runs. The ratios repeat: round 4's
own cost (`r4-adaptive`/`r3-adaptive`) is dash 1.24, Bash 1.24, ash 1.17,
zsh 1.18 (above: 1.24, 1.25, 1.19, 1.25). The fine buckets' cost
(`r4`/`r4-adaptive`) varies more with the runner, zsh 2.05 above and 3.87
here. The `diverse` workload (8,000 varied keys) reproduces it without
AM's catalog: dash 4.4x, Bash 2.4x, ash 8.6x, zsh 5.7x.

**What was wrong, and what holds instead:**

1. *Round 3's cost was "mostly the fine buckets".* It was all of it, in
   every shell: `r3-adaptive` is within 3–12% of `src`. The caps cost
   nothing measurable on real data; they cost on hostile near-cap lines
   only (trailing spaces 4x, `\n` escapes 1.8x, as round 3 reported).
2. *Round 4 costs +40–80%, in the eval-free core and the per-line
   handler.* That split was measured on top of the fine buckets, which make
   every call and every local dearer (claim 3). Round 4's own cost,
   `r4-adaptive` against `r3-adaptive`: dash +24%, Bash +25%, ash +19%,
   zsh +25%.
3. *Pre-declaring names is the fix for the handler.* It helps only dash and
   ash, and mainly because the fine buckets made fresh locals dear:
   `r4-nofresh` (dash 5.95 s) is slower than `r4-adaptive` (4.58 s).
4. *A synthetic catalog stands in for the real one.* Only if its keys vary
   as the catalog's do (claims 4 and 5, `bench.sh`'s `diverse` workload).
5. *Bash does not mind many variables* (claim 3) and still pays 1.4x for
   the fine buckets: another mechanism, not yet identified.

So the decision for adoption is the duplicate buckets: round 3's
always-fine ones were a simplification with a large cost, and main's
adaptive ones are the faster design in every shell. Round 4 on top of
them costs about a quarter.

## What v2 alone did not do (round 3 above changes the first point)

- **Less code.** The core is 1,086 lines against 1,062 (comments included),
  `yamx-typed.sh` is 144 against 142, plus the 130-line library. The gain
  is structure and one checked place for the rules, not size. v1's size
  promise rested on replacing the mechanics, which are what keeps the core
  linear.
- **One eval site.** The core keeps its 28 evals for per-depth
  variables. Routing them through `shc_set`/`shc_get` would centralize the
  trust boundary, at one more function call per node: measure first.
- **ShellCheck can't see actions inside a heredoc.** A gate step could lint
  the `shc_show` output of every table.

## If adopted

1. Ship `sh-staged.sh` as its own file in `src/`, and have
   `scripts/distribute.mjs` inline it into each standalone `yamx.sh` (there
   are already `@minimal`/`@balanced` markers). Its own ShellSpec file,
   built from `probe.sh`.
2. Move tables in one at a time, each a commit through the full gate.
3. Lint the generated code (`shc_show`) in `scripts/lint.sh`.
4. Optionally, `yamx-cli.sh rules`, and docs that quote the tables.
5. Later, a separate repo for `sh-staged.sh` if another project wants it.
