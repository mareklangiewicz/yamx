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

- `sh-staged.sh`: the library, about 130 lines, no yamx names. Reusable as is.
- `src/`: the four shell files of `src/`, with the grammar as rule tables.
  `src/yamx.sh` holds a copy of the library between `@staged-begin` and
  `@staged-end`, as `scripts/distribute.mjs` would inline it.
- `probe.sh`: checks the library itself (names, quoting, lint, order,
  `shc_show`, the argument scanner).

Run:

    dash prototype/sh-staged/probe.sh          # also bash, busybox ash; zsh: zsh -c 'emulate sh; . prototype/sh-staged/probe.sh'
    YAMX_DIR=prototype/sh-staged/src YAMX_IMPL=shell YAMX_SHELL=dash shellspec --format progress spec
    sh -c '. prototype/sh-staged/src/yamx.sh; . prototype/sh-staged/src/yamx-typed.sh; shc_show yamx_typed_from_scalar'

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
| `shc_show NAME` | print the table and the generated code |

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
  byte-identical.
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
