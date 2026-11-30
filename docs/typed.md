# Typed resolver and JSON export

The core parser gives each scalar no meaning (see [B](balanced.md#scalars)). The
**typed resolver** (`yamx-typed.sh`, `yamx-typed.mjs`, `yamx-typed.lua`)
turns scalars into strings, integers, booleans and null. It accepts only the
spellings that common YAML 1.1 and 1.2 readers all read the same way, and
rejects every other spelling, so a typed document means the same thing to
yaml.v2-style 1.1 loaders and to 1.2 Core readers. The gate checks that claim
against independent YAML 1.1 and 1.2 readers.

## Reading

| Scalar | Value | Otherwise |
| --- | --- | --- |
| plain `null`, `true`, `false` (lowercase only) | null, booleans | other case forms are `E_SPELLING` |
| plain `0` or `-?[1-9][0-9]*` within ±(2^53−1) | integer | beyond the range, and `-0`, are `E_RANGE` |
| plain text starting with `[A-Za-z_/]` | that string | the nine excluded words below are `E_SPELLING` |
| double-quoted, with only `\"`, `\\`, `\n`, `\t` and `\r` as escapes | the decoded string | any other escape is `E_ESCAPE` |
| any other plain spelling | — | `E_SPELLING`: double-quote it |

The excluded words, in any case form, are `null`, `true`, `false`, `yes`,
`no`, `on`, `off`, `y` and `n`: YAML 1.1 reads them as booleans or null. So
`NO`, `Yes` and `True` are rejected, and `"no"` is the string `no`. Floats
(`9.3`), signs (`+1`), leading zeros (`007`), `~`, `.inf`, `0x1F`, `$HOME` and
`-5x` are all `E_SPELLING`; quote them to mean strings. A string holds the
characters the core accepts (printable ASCII and, in B, the UTF-8 of
[B's byte rule](balanced.md#bytes)) plus the LF, TAB and CR that `\n`, `\t`
and `\r` decode to. YAML's other escapes, such as `\x41`, `\u00e9`, `\0` and
`\N`, are `E_ESCAPE` (#22).

```yaml
name: YAMX            # string
port: 8080            # integer
debug: false          # boolean
proxy: null           # null
version: "1.0"        # string; plain 1.0 is E_SPELLING
answer: "no"          # string; plain no is E_SPELLING
path: "C:\\tools"     # string C:\tools
city: "Kraków"        # string, UTF-8 inside quotes (B only)
lines: "a\nb"         # string a, LF, b
```

## Writing

`generate(value, toScalar)` writes:

- null, booleans and integers plain;
- a string plain exactly when reading it back gives the same string, and
  otherwise double-quoted, with UTF-8 written raw and only the five escapes
  `\"`, `\\`, `\n`, `\t` and `\r`. Output is canonical, so
  it is stable after one round, and `parse(generate(v))` equals `v` by value
  (`===` in JS, `==` in Lua).

Writers judge a number by its value, not its spelling or subtype (#29). A
value equal to a safe integer is written in its canonical spelling, so `-0` is
written `0` and a Lua 5.4 float `3.0` is written `3`; neither the JS `-0` sign
nor the Lua float subtype survives a round trip. Only the reader rejects the
spelling `-0`, because YAML readers disagree on it.

Error codes follow the cause. `E_RANGE` is a number that is not a safe
integer, such as `1.5`, NaN or 2^53. `E_STRING` is a string holding a
character the core refuses, such as NEL or U+2028, or a control byte other
than LF, TAB and CR. A record cannot carry such a control at all, so there
it is `E_CHARACTER` ([records](interfaces.md#records)). `E_VALUE` is anything that is not a typed value: another kind, or a
malformed record. The core then checks the written scalar for the profile
(`E_SCALAR`): in [M](minimal.md), every string is quoted and only strings can
be written.

## Values in each language

- **JavaScript:** strings, booleans, `null` and safe-integer Numbers.
  `import { fromScalar, toScalar } from './yamx-typed.mjs'`.
  `isSafeIntegerText(text)` (Lua `typed.is_safe_integer_text`) says whether
  an integer spelling, with an optional `-`, is within ±(2^53−1); it checks
  the digits, so no conversion rounds first.
- **Lua:** strings, booleans, integers and the `typed.null` singleton from
  `require('yamx-typed')`. The range is checked on the digits before
  `tonumber`, and Lua 5.4 gets integer subtypes. An integral float such as
  `3.0` is written `3`, as in Lua 5.1, and reads back as an integer. See
  [Lua](lua.md).
- **Shell:** records of kind `str`, `int`, `bool` and `null`; a `str` record
  holds the exact decoded string, TAB and CR included, and a `null` record an
  empty value. Under the default LF record terminator a string holding LF is
  `E_RECORD` on its input line; choose another
  [`--rs`](interfaces.md#records) to carry it. An
  `int` record holds an integer spelling, `0`, `-0` or `-?[1-9][0-9]*`, and
  `-0` is written `0` like a native `-0`. Any other text, such as `1.0`,
  `1.5` or `+1`, is a malformed record (`E_VALUE`), whereas a native `1.5` is a
  number outside the range (`E_RANGE`).

## JSON export

The **JSON add-on** (`yamx-json.sh`, `yamx-json.mjs`, `yamx-json.lua`)
serializes values, one way; there is no JSON input and no text shortcut.

- JS `toJSON(value)` and Lua `to_json(value)` take parsed values; the shell
  `yamx_json [--sep C] [--rs C] FILE|-` takes parse records. The CLIs' `json`
  operation parses a document with `--resolver`, then exports it.
- It accepts exactly the typed value range, checked by the core's generate
  with the same node numbers and paths: `E_VALUE`, `E_RANGE` and `E_STRING`,
  plus the structural `E_SYNTAX`, `E_KEY`, `E_DEPTH` and `E_DUPLICATE`. Raw
  values are strings, so they export as JSON strings with their quotes.
  Scalars are checked against the typed range only, never against what the
  profile can write, so raw M values export too; the structure still follows
  the core's profile, so the standalone M add-ons take flat mappings, and
  their strings hold only M's characters.
- The format is insertion order, two-space indentation, one final LF, `{}` and
  `[]` for empty collections, `-0` as `0`, UTF-8 written raw, and only `"`,
  `\`, LF (`\n`), TAB (`\t`) and CR (`\r`) escaped.
  `__proto__` and `constructor` are ordinary keys.

```sh
sh yamx-cli.sh --resolver typed json config.yaml
```

```json
{
  "name": "YAMX",
  "port": 8080,
  "debug": false,
  "proxy": null,
  "version": "1.0",
  "answer": "no",
  "path": "C:\\tools",
  "city": "Kraków",
  "lines": "a\nb"
}
```

## Costs

Every language decodes and escapes a string with a few whole-string passes
(shell IFS splits and `read` lines, JS `replace`, Lua `gsub`), never per
character. The shell JSON emitter holds one record and the open collection
kinds by depth.
The scaling driver measures long runs of the five escapes, dense UTF-8 and
large flat and nested trees; see [quality discipline](quality.md#complexity-and-resource-discipline).
