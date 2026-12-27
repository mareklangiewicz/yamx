# Working on YAMX

## Purpose

YAMX is the project name; YAM(X) denotes a parameterized family of small YAML
subsets. Parameters may be boolean, numeric, enum, or set values. Small parsers
and validators, especially shell implementations, are a design goal. Do not
drift toward a general YAML parser or introduce a framework for hypothetical
future features.

## Current scope

- Profile letters identify curated feature bundles, rather than individual
  features or use cases. Specifications define inclusion relationships; names
  do not. Experimental status is separate from profile names.
- YAM(M) — Minimal (docs/minimal.md) and YAM(B) — Balanced (docs/balanced.md)
  are implemented and experimental. B is a strict language superset of M with
  the same untyped view. B is the default; M is selected explicitly.
  Standalone files have their one profile fixed.
- Each language has four files in `src/` (#21): the core parser with the
  built-in raw resolver (`yamx.*`), the typed resolver (`yamx-typed.*`), the
  JSON add-on (`yamx-json.*`) and the CLI (`yamx-cli.*`). The core never gives
  a scalar meaning; resolvers do (GLOSSARY.md, docs/typed.md,
  docs/interfaces.md). `dist/` holds the same 12 files per profile, assembled
  by `scripts/distribute.mjs`; never edit them by hand.
- Keep future ideas separate from implemented guarantees.
- Maintain independent shell, plain JavaScript, and Lua implementations.
- The shell implementation uses shell builtins, including `local` (ADR 0001), plus
  cat, mkdir and rm with private temporary storage only to stage standard
  input, which every operation reads twice. Justify and test added
  dependencies. Keep this implementation independent of JavaScript.
  For supported shells and scoping guidance, see docs/interfaces.md.
  Resolvers are shell functions.
- JavaScript uses native ES modules and Node builtins, with no build step or
  runtime packages. Keep the library independent of any GitHub Action wrapper.
- Lua targets Lua 5.1/LuaJIT and newer Lua, using builtins only in the library.
  The files load each other with `require` only. The Lua CLI additionally uses
  POSIX sh/test for regular-file checks. See docs/lua.md.
- Use real YAML 1.2 syntax and explicitly documented scalar semantics.

## Behavioral contract

- Reject input outside the selected profile, including malformed bytes.
  The shell implementation's one exception is NUL: dash, Bash and ash `read`
  drop it silently, so input without NUL is its documented precondition
  (ADR 0001), and the NUL specs run for JS and Lua only.
- Never evaluate input as shell or JavaScript code. Shell `eval` splices in
  only text the library writes; data passes by name (`\$var`), and a name
  built from data is checked against `[A-Za-z0-9_]` right before its eval.
- Validation must enforce the same grammar as parsing.
- Emitters must reject unrepresentable values; do not coerce or discard them.
- An extension must preserve the meaning of documents accepted by its base.
  Experimental profiles may intentionally change with their specs and tests;
  migration/version ceremony waits until the project is declared stable.
- Specify parameter relationships rather than assuming all profiles form a
  chain or that larger numeric values always broaden the language.
- Avoid quadratic work in validate, parse, and generate, including long keys
  and values. Explain costs and check adversarial scaling. Qualify claims about
  interpreter/runtime internals; timing alone is not a complexity proof.

## Tests as documentation

Use ShellSpec for the shared behavioral suite in `spec/`, which runs through
each language's CLI. Group examples by language rule
with Describe/Context/It and keep representative examples visible inline.
Parameterize repetitive boundary cases without hiding the rule being tested.

For each grammar change, cover acceptance, decoded meaning, nearby rejection
cases, generation where applicable, and interaction with existing features.
Assert independently expected results, not just agreement between parsers.
Keep diagnostics useful and test stable error codes and line numbers.

Before changing code or quality controls, read `docs/quality.md` for the
regression-first workflow, resource budgets, and definition of done.
`sh scripts/check.sh` is the complete gate; dash, Bash, native zsh, and mksh
are required targets. `sh scripts/check.sh --quick` is the seconds-long editing loop
and the pre-push hook; the complete gate and the heavier jobs run in CI.
Agents push finished batches to main themselves, without asking, until YAMX
1.0 (Marek, 2026-11-29). After a push, run `gndx ci wait REPO_DIR` in the
background and keep working: it ends when the push's runs have, and prints what
failed. Run local tests one at a time, never in
parallel: CI jobs may run in parallel, the developer's machine may not.
Web page: `site/`, deployed from main by `.github/workflows/pages.yml`; read
docs/quality.md#web-page before changing it.
Node's built-in tests supplement ShellSpec for API and cross-language checks.
Document any checks that could not run. Change grammar, implementation, and
executable examples together. Keep the implementation understandable before
trying to optimize it.

## Agent skills

### Issue tracker

Issues and specs live in GitHub Issues. Before tracker operations, read
`docs/agents/issue-tracker.md`.

### Triage labels

Use the five canonical triage labels. Before triaging or changing triage
labels, read `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout. Before exploring the codebase, read
`docs/agents/domain.md`.
