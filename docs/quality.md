# Quality discipline

YAMX is experimental. Intentional grammar changes update the specification,
implementations, and executable examples together. There is no migration or
profile-version ceremony yet; reconsider that when the project is declared
stable. Tests describe the current contract rather than freezing every past
experiment.

## Fast loop

Install Node 24+, dash, Bash, native zsh, mksh, Lua 5.1, LuaJIT, Lua 5.4,
ShellSpec 0.28.1, and ShellCheck 0.11.0.
Local lint uses `shellcheck-capped` (Marek's systemd cgroup wrapper); on another
Linux machine provide an equivalent memory-capped wrapper. `scripts/lint.sh`
requires exactly the pinned ShellCheck release, because releases differ in what
they flag. Lint runs only locally and in the fast CI job, which installs that
release with a checked SHA-256; the Alpine gate skips it.

```sh
sh scripts/setup.sh          # npm ci, install local hooks, verify dependencies
sh scripts/setup.sh --verify # detect missing tools, oracle, or hook configuration
sh scripts/check.sh          # authoritative fast gate
sh scripts/check.sh --quick  # seconds: drift, lint, copy guide and page tests; the pre-push hook
```

`--quick` is an editing loop, not a gate: it skips the three-language matrix
and never records a pass.

Set `SHELLSPEC=/path/to/shellspec` to select a checkout explicitly. Otherwise a
repo-local `.tools/shellspec/shellspec` takes precedence over PATH. To install
the baseline without changing a global installation:

```sh
git clone https://github.com/shellspec/shellspec.git .tools/shellspec
git -C .tools/shellspec checkout 90e48c950239f3b8a9fdfa3e869592872c77b981
```

Setup preserves an
existing custom hooksPath and asks you to integrate the hook yourself. A new
clone needs setup: Git deliberately does not install repository hooks.
The standalone `node --test test/setup.test.mjs` checks fresh-clone installation,
verification, custom-hook preservation, and propagation of gate failures. It uses
the npm cache populated by setup, without network access.

The gate first rejects stale standalone artifacts and tests the drift check
itself. It also runs the shared specification through each language's CLI, and
`spec/standalone.test.mjs`, against the exact distributed files of each
profile, each usage path copied alone into its own directory. See [standalone artifacts](distributions.md) for
assembly, provenance and complete sizes. Each distribution stage retains the
same two-minute budget. The size, revision and example blocks in the README and
distributions page are generated from the committed files and checked for
drift. Each documented copy/download snippet runs verbatim for both profiles in
an empty directory outside the checkout, with a local `curl` stand-in. Relative
documentation links and anchors must resolve.

The gate runs bounded ShellCheck, JavaScript syntax checks, and the shared
ShellSpec specification in `spec/` through the CLI under test
(`spec/spec_helper.sh`): `yamx-cli.sh` under dash, Bash, zsh and mksh, `yamx-cli.mjs`,
and `yamx-cli.lua` under Lua 5.1, LuaJIT and Lua 5.4. It covers the core and
raw resolver (`core_spec.sh`), the typed resolver (`typed_spec.sh`), JSON
export (`json_spec.sh`), the CLI contract and records (`cli_spec.sh`) and the
shell library alone (`shell_spec.sh`). `spec/api.test.mjs` checks the JS API,
seeded trees against independent YAML 1.1 and 1.2 readers, and JSON export
against `JSON.stringify`, also through the shell add-on and the Lua CLI;
`spec/lua_api.lua` checks the Lua API under each Lua. YAMX_IMPL, YAMX_SHELL,
YAMX_LUA and YAMX_DIR select the target in focused invocations.
Every target is required; missing tools fail. Independent checks continue after
failure, and the final exit status aggregates the failures.

CPU-heavy work runs on GitHub runners, not the developer's machine. The
pre-push hook runs only `--quick`, which catches the usual misses (stale `dist/`
or copy guide, lint) in seconds. The complete gate is CI's fast job, and the
Alpine, deep and browser jobs follow; a push to main deploys the page only
after all of them pass. Run the complete gate locally when a change needs it
before pushing, for example a new required tool. A long hook once outlived the
push connection, and `git push` died with SIGPIPE with no refs landed (#12).
After every push, confirm that `git ls-remote origin main` matches
`git rev-parse HEAD`.
The complete three-language matrix takes a few minutes; individual stages
retain the budgets below rather than a brittle total-time assertion.

ShellCheck has a 30-second wall/CPU budget and a 512 MiB data-segment limit,
in addition to the local cgroup or container memory limit. Limits apply only to
lint: V8 needs a larger virtual address space even for syntax checks.
Each gate stage has a two-minute timeout; individual CLI probes have five
seconds. ShellSpec runs receive a private temporary directory, avoiding races
between concurrent gate invocations.

## Regression-first changes

For each confirmed bug, add a public API or CLI reproducer, observe it fail on
the old implementation, then fix it and retain the example. Exercise the shared
specification when the guarantee applies to all three implementations.
Every grammar change covers acceptance, decoded meaning, nearby rejection, generation, and
interactions with existing constructs. Tests state independently expected
results; implementation agreement and round trips alone are insufficient.

Use behavior names and explained gotchas so the specs teach the contract.
Verify exit status, stdout, diagnostic code and line where promised; error prose
is not stable. Include late failures to prove no partial stdout on invalid data.
Cover malformed API values, usage/input/output failures, unusual file paths,
caller cwd and environment, and long keys/values. A dead or timed-out process is
a failed check, not evidence that malformed input was rejected correctly.

Two ShellSpec gotchas:

- `Parameters` applies to every `It` in its block, not just the next one, so
  give each parameterized example its own `Context`. Otherwise later examples
  silently run once per row.
- Never pass test data as the `printf` format: `Data printf "$1"` fails, or
  changes meaning, when the data starts with `-` or contains `%` or `\`. Use
  `Data printf '%s\n' "$1"`, or `%b` when the data needs escapes.

The development-only `yaml` package is locked with integrity metadata. Oracle
checks explicitly select YAML 1.2 Core and preserve keys as a Map. They compare
accepted documents against values generated independently of any parser.
The oracle does not define which documents either profile accepts. Deterministic
seeds make generated failures repeatable; minimize any discovered failure into
a permanent explained example. See https://eemeli.org/yaml/ for the oracle API.

## Complexity and resource discipline

Validation, parsing, and generation must avoid quadratic algorithms, measured
in total input/output bytes, including long keys and values. Linear work is
preferred; justified sorting is allowed. Explain the algorithm and use
adversarial scaling measurements as evidence. Timing cannot prove asymptotics,
and POSIX/JS interfaces do not promise formal bounds for every implementation.

The shell core uses shell builtins, including `local` (ADR 0001). It reads lines with
`read`, matches them with `case`, and splits them with `IFS`, which stay
linear; pass 1 checks a whole document in a subshell, and pass 2 writes only
for an accepted one. Duplicate keys go into LF-separated buckets per open
mapping, compared as whole keys with one `case` match, and unset when the
mapping closes. A bucket is named by the key's length and first character,
after an `IFS` split turns punctuation into `_`; once one holds 32 keys, its
later keys go to finer buckets that add the last three characters. That
keeps numbered keys (`key_1` to `key_16000`, quadratic with coarse buckets
alone) linear, and keeps the variable count low for varied keys (AM's
catalog ran 60% slower with fine buckets for every key). It retains no growing key or
output string: long results are joined in 4 KiB chunks, and paths are built
only for diagnostics. JS and Lua use one pass over lines, per-mapping key
sets, arrays and a final join; their expected costs depend on the engine. Do
not advertise proven worst-case linear runtime.

Keys have no length bound in either profile, a known YAML compatibility
limitation; strict oracle checks use keys within YAML's 1,024-character limit,
while long-key workloads check behavior and resource use separately.

Shell code avoids these forms, each measured quadratic in at least one
required shell (prototype `prototype/pure-shell-core`, `1f61dc4`, and #31):

- a loop over each character (`${s#?}`);
- removing a long literal prefix or suffix (`${x#"$long"}`), except in zsh;
- `${s%%"*}` or `${s#*"}` when the match is far, as in a cut past a long
  key (records split with `IFS` instead), and `${x%%[! ]*}` past a long run
  in Bash;
- trailing trims via `##*[! ]` or `%"$last"*`, and `##*[!\]` over a long
  backslash run (trims go through `read`; runs are counted from an `IFS`
  split);
- one `$(...)` per node: a fork each;
- in dash and ash, a growing variable table: every variable access slows,
  45x at 27,000 variables;
- `${s//pat/rep}` in zsh (95 s at 400 KB), though Bash and ash run it
  linearly, and dash has none.

`IFS` white space (space, TAB and LF) collapses runs, so a split on it is not
injective: LF goes through `read` lines instead, and TAB through an `IFS`
split only without adjacent or edge TABs. Otherwise zsh splits on a doubled
TAB (no longer white space there), Bash and ash use `${s//}`, and dash walks
the runs, quadratic in their number. Records separated by TAB likewise use
the doubled TAB or a `\001` substitution, and dash a cut past the key,
quadratic in long keys. Both dash routes are known gaps (#33).

The shell uses builtins including `local`. The external commands `cat`, `mkdir` and `rm`
stage standard input, which every operation reads twice, in private
temporary storage. This is an independent shell implementation, not a
wrapper around the JavaScript parser. Input must remain stable while
processing, and must not hold NUL, which dash, Bash and ash `read` drop
silently.

The typed resolver (#25) decodes and escapes each string with a few
whole-string passes in every language (shell `IFS` splits and `read` lines,
JS `replace`, Lua `gsub`), never per character. JSON export checks values
with the core's generate checks and the typed range, then writes them in one
pass; the shell emitter holds one record and the open collection kinds by
depth.

Lua uses bounded byte/line scans, ordered node lists, and per-map key tables.
Quoted strings copy spans into a list and join once; trimming scans from the
end, avoiding unanchored suffix searches on long runs of interior spaces.
Collection depth is bounded at 32. Lua hash-table lookups have expected rather
than guaranteed constant cost; this is not a worst-case linearity proof.
The scaling driver includes Lua 5.1, LuaJIT and Lua 5.4.

## Web page

The page in `site/` uses the exact standalone JS libraries, so it has no parser of its
own to verify. The gate (`test/site.test.mjs`) checks:
- every page example against its profile under each resolver, using the manifest's expected error codes and lines per resolver (an unlisted resolver must accept the example);
- the DOM-free playground logic: drafts, the resolver choice, evaluation, the explicit final-LF fix and the live-size limit;
- that each copy-guide cell lists its language's four usage paths in order, with sizes summed from the dist files;
- that every layout renders each section exactly once and adds no text of its own;
- that the build ships the exact libraries and pins every link to the built commit.

A browser textarea converts pasted CRLF and CR to LF before any script sees it,
so the page reports that conversion at paste time instead of offering a CRLF fix.

`test/browser.test.mjs` serves a fresh build under `/yamx/` and drives headless
Chromium through Playwright, which is pinned in `package-lock.json`. It checks:
- every layout at desktop and phone widths;
- the example JSON and diagnostics under each resolver;
- draft retention across profile, resolver, example and layout switches;
- the newline fix and the paste notice;
- Copy, the remembered theme and layout, and the deferred validation of large input;
- that no request leaves the page's own origin and no script errors occur.

It also prints measured parse times; B typed parse plus `toJSON` took about 0.2 s for 1 MiB and 0.7 s for 4 MiB in Chromium here, which set the 1 MiB live limit. CI runs this check as the `browser` job of the Quality workflow. Locally run `node --test test/browser.test.mjs`, optionally with `YAMX_CHROME=/path/to/chrome` instead of Playwright's Chromium; it is not part of `scripts/check.sh`.
Set large inputs with `page.evaluate`, not `page.fill`: a failing `fill` echoes its whole argument into the error.

`.github/workflows/pages.yml` deploys only after the Quality workflow succeeds for a
push to main, building from that same commit, so a push to main is the deploy
authorization. After deploying, `scripts/verify-pages.mjs` polls the live
`generated.mjs` until it carries that commit, and fails after a bounded wait.

## Deeper loops

```sh
sh scripts/portability.sh        # pinned Alpine base, gate without lint + BusyBox ash
sh scripts/portability.sh --deep [STEP] # mutations in dash/bash/zsh + full scaling samples
```

Use `ENGINE=docker` instead of the default Podman if desired. Containers mount
source read-only, copy the code into disposable storage, disable runtime network,
and cap memory at 768 MiB and processes at 256. The copy holds exactly the
files `git ls-files --cached --others --exclude-standard` lists, with their
working-tree content. Results go to `.quality-out/`.
The Node/Alpine base is pinned by digest, ShellSpec by commit, and npm dependencies
by lockfile. Alpine utility packages still receive repository updates; their
versions are printed so results can be interpreted. Ubuntu CI also records the
runner image and uses Node 24.16.0. Updating pins is a deliberate tested change.

The mutation catalogue (`scripts/mutation.mjs`) injects meaningful faults into
disposable copies of every `src/` file: the core, typed resolver, JSON add-on
and CLI of each language. Each entry names the checks that must catch it.
Clean baselines, against `src/` and through the standalone CLIs, and
syntactically valid mutants are required; timeouts and process failures abort
the check. Every listed mutant must be caught by a failed assertion. A
survivor calls for investigation, not lowering a coverage target: the first
run found that no byte spec fed a NUL. When refactoring changes a mutation
anchor, update it and verify detection with `--only NAME`; `--only 'A|B'`
checks several entries against one set of clean baselines. Each mutant is
assembled into the standalone files, and the shared specification through the
standalone CLIs of its listed profiles must catch it too; guards of native
values that records cannot express, such as sparse arrays and cycles, list
none. The deep steps run the catalogue under dash with Lua 5.1, Bash with
LuaJIT and zsh with Lua 5.4, each with `--skip-js`, and the JS mutants once in
a step of their own (`--js-only`).

Scaling workloads (`scripts/benchmark.mjs`) exercise increasing record counts,
long plain and quoted keys and values, escape and space runs, dense UTF-8,
duplicates and invalid bytes near EOF, for validate, parse, generate and json,
through the CLIs in every required shell, Node and each Lua. The `typed-*`
shapes run with the typed resolver, the others raw. A table in the script
gives each shape's plan. The pure-shell core runs 5-50 times slower than JS
and Lua on structure, so the shells take a quarter of the sizes (64 to 1024
at full size), with the same 4x steps. Among the shells, json and the
costliest shapes run only under dash, to bound the run: json reuses the
core's passes, which the other operations measure in every shell. `--only
TARGET[,TARGET...]` keeps the named targets for focused re-measurement. `--distribution` measures the standalone CLIs, marked with
`distribution: true` in the JSONL. Full runs record three samples and report
the median as JSONL. A workload gets 15 seconds and each target of a driver
run gets six minutes, about 1.6 times the most a target has taken on a slow
CI runner. CI preserves the measurements as an artifact. These generous hang guards are gates; relative
performance thresholds await measurements stable enough to justify them.

The deep checks are six named steps in `scripts/container-check.sh`: one
mutation step per shell, one for the JS mutants, and the two benchmark runs.
CI runs each step as its own job of the `deep` matrix, in parallel; `--deep`
without a step runs them all, one at a time. Each step has a whole-run budget
in `scripts/deep-budget.mjs` (seven and a half minutes per mutation run and
ten per benchmark run, plus a setup allowance), and `test/deep-budget.test.mjs` checks that the matrix
lists exactly the script's steps and that each fits the job's
`timeout-minutes`. An exceeded budget fails its step with its name instead of
as a CI timeout; `--deep STEP` reruns one step locally. Each run prints how
much of its budget it used, and a benchmark also prints each target's use.
Past three quarters of a budget that line is a GitHub warning: raise the
budget in `deep-budget.mjs` or give the step less work.

A manual run of the Quality workflow can narrow its jobs to what a change
needs. `jobs` names the jobs to run: `fast`, `browser`, `alpine` and deep
steps; empty runs all, and every other job is skipped. `only` narrows the
mutation steps like `--only`; a step that `only` leaves without mutants
fails. A manual run never deploys the page.

```sh
gh workflow run test.yml -f jobs=mutation-js -f only='JS CLI'
```

Pushes run the workflow only on main. To check a change before it lands
there, push it to a scratch branch and dispatch on that branch, then delete
the branch:

```sh
git push origin HEAD:scratch/NAME
gh workflow run test.yml --ref scratch/NAME -f jobs=fast
git push origin --delete scratch/NAME
```

CI runs fast, Alpine, and deep checks on pushes to main and on pull requests,
and weekly to expose environment drift. GitHub's runtime job limits bound whole
jobs as well. Workflow configuration alone does not establish required branch
protection.

## Definition of done

| Rule | Evidence |
| --- | --- |
| Public contract matches implementations | Shared specs, API/CLI and oracle checks |
| Reported bug stays fixed | Reproducer observed red, then green |
| All required environments work | Fast gate and Alpine/BusyBox job |
| Tests detect critical faults | All reviewed mutants detected in dash/bash/zsh and each Lua |
| No known quadratic work | Algorithm review, long-input regression, scaling artifacts |
| Runtime dependencies stay small and portable | Review plus minimal Alpine userland |
| Lint suppressions are justified | Comment at every suppression; lint gate |
| Tools/hooks are installed and effective | Setup verification and fresh-checkout regression |
| Rules and docs remain true | Review affected docs and commands when changing their mechanism |

Completion reports state what changed, which checks ran, and any failures or
skips. When pushed, inspect the CI result before calling CI verified. Review
clarity, independence of implementations, complexity, and dependency additions;
a green suite does not replace judgment. Do not claim checks that did not run.
