# Interfaces: libraries, CLIs, records and resolvers

Every language has the same four files (#21): the **core** (`yamx.*`), the
**typed resolver** (`yamx-typed.*`), the **JSON add-on** (`yamx-json.*`) and
the **CLI** (`yamx-cli.*`). Each file needs the ones before it beside it. The
core parses and generates the profiles of [M](minimal.md) and [B](balanced.md);
a resolver gives scalars meaning; see [typed and JSON](typed.md).

Under `src/`, the combined files take the profile last, `'M'` or `'B'`,
defaulting to B. The standalone files under `dist/minimal` and `dist/balanced`
have one profile fixed and take no profile argument; their CLIs accept only
their own `--profile`.

## Resolvers

A resolver is a per-scalar hook (#16): `parse(text, fromScalar)` turns each
scalar into a value, and `generate(value, toScalar)` turns each value back
into a scalar. Parse without a hook returns the untyped view; generate always
needs one. The core calls the hook once per scalar, in document order, never
for keys or empty collections, and adds the line and the path to its
rejection. The core then checks every written scalar (`E_SCALAR`), and
resolvers can call the same check, `isScalar`, to choose a spelling.

The **raw** resolver is built into every core: its values are the scalars
themselves, and it writes only strings (`E_VALUE`). The **typed** resolver is
the file `yamx-typed.*`. A user resolver is a few lines:

```js
import { parse, raw, reject } from './yamx.mjs';
// Versions stay strings; NO is refused; every other scalar stays raw.
const fromScalar = s => s === 'NO' ? reject('E_SPELLING', 'write "no"') : s;
parse('version: 1.10\n', fromScalar).get('version'); // '1.10'
```

| Language | Hooks | Rejection |
| --- | --- | --- |
| JavaScript | `fromScalar(scalar)`, `toScalar(value, profile)` | `reject(code, message)`, exported by the core |
| Lua | `from_scalar(scalar)`, `to_scalar(value, profile)` | `return nil, code, message` |
| Shell | `NAME_from_scalar SCALAR`, `NAME_to_scalar KIND VALUE`, setting `yamx_value` | set `yamx_code` and `yamx_message`, then `return 1` |

`toScalar` also receives the profile, so a resolver can ask `isScalar(text,
profile)` which scalars that profile accepts; standalone cores pass their one
profile. A shell resolver is a NAME whose two functions the core calls in
its own shell (ADR 0001): `NAME_from_scalar` sets `yamx_value`, and the record
kind through `yamx_kind`, preset to `scalar`; `NAME_to_scalar` sets
`yamx_value` to the scalar to write. A hook that returns nonzero without a
code is a resolver failure (`E_IO`, exit 2). Hooks may call
`yamx_is_scalar TEXT`, the core's scalar check for the profile, and
`yamx_is_string TEXT`, which says whether a string is in the typed range: the
characters the core accepts plus LF, TAB and CR. Names starting with `yamx_`
are the library's.

```sh
# Versions stay strings; NO is refused; every other scalar stays raw.
versions_from_scalar() {
  case $1 in NO) yamx_code=E_SPELLING yamx_message='write "no"'; return 1 ;; esac
  yamx_value=$1
}
versions_to_scalar() { yamx_value=$2; }
yamx_parse --resolver versions config.yaml
```

## JavaScript

```js
import { parse, validate, generate, raw, reject, isScalar, isKey, YamxError } from './yamx.mjs';
import * as typed from './yamx-typed.mjs';
import { toJSON } from './yamx-json.mjs';

const tree = parse('name: YAMX\nport: 8080\n', typed.fromScalar); // Map { name → 'YAMX', port → 8080 }
generate(tree, typed.toScalar);  // 'name: YAMX\nport: 8080\n'
toJSON(tree);                    // '{\n  "name": "YAMX",\n  "port": 8080\n}\n'
parse('flag: Yes\n');            // Map { flag → 'Yes' }: the untyped view
validate('a: "x\n');             // throws YamxError: E_SYNTAX line 1
```

Mappings are `Map`s, sequences arrays. `YamxError` has `code`, `line` and
`path`; its message is `CODE line N: message (at path)`. Argument errors are
`TypeError`s. Paths name keys and sequence indexes from 0.

Three checks expose the core's rules. Each takes the profile last, defaulting
to B:

- `isKey(key, profile)`: whether generate can write the key, plain or, in B,
  double-quoted.
- `isPlainKey(key)`: whether the key matches the plain rule, so generate
  writes it bare.
- `unsupportedCharacter(text, context, profile)`: the index of the first
  character the profile refuses in that context, or -1. The context is
  `'document'` (the default), `'string'`, which adds the TAB and CR a typed
  string may hold, or `'record'`, which in B also admits every other
  well-formed character, so that a record's key, scalar or string check can
  judge it. Documents, typed strings and the CLIs' record readers all use
  this one rule.
- `nodeLine(text, n)`: the input line of the nth node after the root, in
  preorder from 1. Blank, space-only and comment lines hold no node, and
  every other line holds one, so callers can report on a parsed node by its
  line, as the CLI does for `E_RECORD`.

## Lua

The same functions, with tagged ordered maps and `typed.null`; see
[the Lua page](lua.md).

## Shell library

```sh
. ./yamx.sh
. ./yamx-typed.sh  # only for --resolver typed; needs yamx.sh first
. ./yamx-json.sh   # only for yamx_json; needs yamx.sh first
yamx_validate [--profile M|B] [--sep C] [--rs C] [--resolver raw|typed|NAME] FILE|-
yamx_parse    [--profile M|B] [--sep C] [--rs C] [--resolver raw|typed|NAME] FILE|-
yamx_generate [--profile M|B] [--sep C] [--rs C] --resolver raw|typed|NAME FILE|-
yamx_json     [--sep C] [--rs C] FILE|-
```

The library uses POSIX shell syntax and selected extensions such as `local`
(ADR 0001). Tested interpreters are dash, Bash, native zsh, BusyBox ash and
Linux mksh R59. Each operation runs in a subshell, which isolates its locale,
options, umask, traps and variables from the caller. It reads its input
twice: the first pass checks everything, and only
an accepted input reaches the second, which writes, so invalid input never
publishes output. `-` therefore stages standard input once into private
temporary storage, with `cat`, `mkdir` and `rm`, the only programs the
library runs. `raw` is built in, and `typed` is the NAME `yamx_typed` from
`yamx-typed.sh`. Input is never evaluated as code, and input holding NUL is
outside the precondition: dash, Bash and ash `read` drop NUL silently. Under
zsh, the UTF-8 structure check is partial: truncated sequences and stray
continuation bytes pass (zsh 5.9 does not split on high bytes in `IFS`).
Excluded and overlong sequences are still rejected.

Use `local` for helper scratch variables. Initialize them explicitly when
the initial value matters, since a bare declaration can inherit the outer
value. Document any local state shared intentionally with called functions
through dynamic scope.

### Android

Both standalone shell CLIs passed a smoke test under stock `adb shell` on a
Samsung SM-T865 running Android 12 (API 32), with Android mksh R59
(2020-05-16). The checks covered local scope, typed validation, file and stdin
parsing, generation, JSON export, malformed input, and staging cleanup.
Copy the four shell files for the desired profile into a writable device
directory, then invoke the device interpreter explicitly:

```sh
adb shell '/system/bin/sh /data/local/tmp/yamx/yamx-cli.sh validate /data/local/tmp/yamx/input.yaml'
adb shell -T '/system/bin/sh /data/local/tmp/yamx/yamx-cli.sh validate -' < input.yaml
```

Stdin staging needs a writable `TMPDIR`. On the tested device, ADB set it to
`/data/local/tmp`.

## Records

Shell parse output, generate input and the CLIs share one record format: one
record per node, in preorder, each ended by the record terminator RS.

```
depth SEP kind SEP key SEP value RS
```

- The first record is the root: depth `0`, kind `map` or `seq`, empty key and
  value. A mapping child carries its key as its text, without quotes, so
  `"a b": 1` gives the key `a b`; a sequence item has an empty key.
- Kinds are `map` and `seq`, plus `scalar` (raw: the value is the scalar text,
  quotes included) or the typed `str`, `int`, `bool` and `null`. Collection and
  null values are empty.
- Depths are canonical decimals up to 32 and grow by one at most. A record's
  parent is the latest collection one level up; scalars have no children.
- The value is the last field, so it may contain SEP. A typed `str` value may
  also hold TAB and CR.
- Records carry any well-formed character, and each field's check judges it:
  a character the core refuses is `E_KEY` in a key, `E_SCALAR` in a raw
  scalar and `E_STRING` in a typed string. Malformed UTF-8 and control bytes
  other than LF, TAB and CR are `E_CHARACTER`, and so is any non-ASCII byte
  under M.
- `--sep` takes TAB or one printable character that cannot occur in a depth,
  kind or plain key: not a space, letter, digit, `_`, `$`, `.`, `/` or `-`.
  The default is `|`, which `IFS='|' read -r depth kind key value` splits
  safely; TAB is IFS whitespace, so `read` would collapse an item's empty key.
  A quoted key can hold the SEP byte, such as `"a|b"`; parse rejects it
  (`E_RECORD`).
- `--rs` takes LF, the default, or one C0 control byte other than NUL, TAB and
  CR, such as `\036` (#22). Under LF, parse rejects a value holding LF, a
  typed string from `\n` (`E_RECORD`). Under any other terminator no value
  or key can hold RS, so LF is ordinary value text: `--rs "$(printf '\036')"`
  carries such strings, and consumers split on RS to match. Record lines
  count by RS, and a missing final RS is `E_NEWLINE`.
- `E_RECORD` is reported on the input line, and its message names the
  option to change.

```
0|map||
1|str|name|YAMX
1|int|port|8080
1|seq|tags|
2|str||a|b
```

Generate checks every record before writing anything; malformed records are
`E_SYNTAX`, `E_KEY`, `E_DEPTH` or `E_DUPLICATE` on their line.

## CLIs

```sh
sh yamx-cli.sh   [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-
node yamx-cli.mjs ...
lua yamx-cli.lua  ...
```

- `parse` prints records: raw `scalar` records without a resolver, typed ones
  with `--resolver typed`.
- `validate` checks structure only, or with a resolver also resolves every
  scalar.
- `generate` reads records and writes YAML; `json` reads a document and writes
  JSON. Both require `--resolver` and otherwise exit 2 with a usage error.
- `typed` loads `yamx-typed.*` from beside the CLI. A value containing `/` is
  a path to a user resolver: a shell file defining the functions
  `from_scalar` and `to_scalar` for shell, an ES module exporting
  `fromScalar` and `toScalar` for JS, and a Lua file returning a table with
  `from_scalar` and `to_scalar` for Lua. The JS and Lua CLIs print a user
  resolver's values as typed records, so they must be strings, safe integers,
  booleans or null.
- The JS and Lua CLIs read and write records with the shell library's checks
  and codes, `--rs` and `E_RECORD` included. `validate` and `json` make no
  records, so they never report `E_RECORD`.
  The Lua CLI also needs POSIX `sh`/`test` for its regular-file check.

## Diagnostics

Exit 0 is success, 1 invalid data, 2 usage, I/O or resolver failure
(`E_IO: ...`), such as a resolver that crashes.
Invalid data never publishes partial output; a failing output device may.
Invalid-data diagnostics start with `CODE line N:`. Parse lines are physical
input lines, comments included; generate errors use preorder node numbers,
which equal record lines. Error prose is not a stable interface. When input
breaks several rules, which one is reported is unspecified beyond the specs.

| Code | Meaning |
| --- | --- |
| `E_EMPTY` | No collection, or an M mapping without entries |
| `E_CHARACTER` | A byte the profile refuses: in documents, outside printable ASCII and LF, or in B outside the UTF-8 that double-quoted scalars may hold; in records, malformed UTF-8 or a control other than LF, TAB and CR |
| `E_NEWLINE` | Missing final LF |
| `E_SYNTAX` | Unsupported syntax, layout or record |
| `E_KEY` | Invalid or excluded key |
| `E_DUPLICATE` | Repeated key in one mapping |
| `E_DEPTH` | More than 32 levels |
| `E_SCALAR` | A resolver wrote an invalid scalar |
| `E_VALUE` | A value the resolver cannot write |
| `E_RECORD` | Parse cannot write a record: a key holds the `--sep` byte, or a value holds LF under the LF `--rs` |
| `E_SPELLING`, `E_ESCAPE`, `E_RANGE`, `E_STRING` | Typed rejections; see [typed](typed.md) |
