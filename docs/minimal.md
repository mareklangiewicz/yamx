# YAM(M) — Minimal

YAM(M) is the smallest profile of the YAM(X) family: a flat mapping of
double-quoted strings. Its status is experimental, which is separate from its
name. Its deliberately small grammar keeps implementation costs visible.

Profile letters name curated feature bundles; the specifications define their
relationships. [YAM(B) — Balanced](balanced.md) is a strict superset: every M
document is a B document with the same untyped view and the same records.

To use M without the rest of the repository, copy the files you need from
[`dist/minimal`](../dist/minimal); see [copy a file](../README.md#copy-a-file).
The standalone M files have M as their one profile; the combined interfaces
under `src/` default to B, so select M there with `--profile M` or `'M'`.

## Document grammar

```ebnf
document = entry, { entry } ;
entry    = key, ": ", '"', { char }, '"', LF ;
key      = first, { rest } ;
first    = "A" .. "Z" | "a" .. "z" | "_" | "$" | "/" ;
rest     = first | "0" .. "9" | "." | "-" ;
char     = ASCII-0x20 .. ASCII-0x7E - '"' - "\" ;
LF       = ASCII-0x0A ;
```

- The document is a nonempty flat mapping, one entry per line, with a required
  final LF.
- Keys follow [B's key rule](balanced.md#keys): `null`, `true`, `false`, `yes`,
  `no`, `on`, `off`, `y` and `n` are excluded in any case, and keys are unique.
- Each value is double-quoted and cannot contain `"` or `\`, so no escapes
  exist. Spaces inside the quotes are significant, at either end too.
- Exactly one space follows the colon. Blank lines, comments, plain or
  single-quoted values, trailing spaces, nesting and every byte outside
  printable ASCII and LF are rejected.

```yaml
name: "yamx"
description: "A parameterized family of YAML subsets"
status: "experimental"
```

## Untyped view and resolvers

The core keeps each value as its exact scalar text, quotes included, exactly
as B does: `name: "yamx"` parses to the key `name` and the scalar `"yamx"`.
The [typed resolver](typed.md) reads every M value as a string, since M values
are always quoted.

`generate` writes `key: "value"` lines. Every written scalar must be a valid M
value (`E_SCALAR`), the root must be a mapping of scalars (`E_SYNTAX`) with at
least one entry (`E_EMPTY`). The typed resolver therefore quotes every string
and cannot write integers, booleans or null in M: M holds only strings. JSON
export checks scalars only against the typed range, so it exports every value
an M parse gives, raw values with their quotes included; the standalone M
add-ons keep M's flat structure.

See [interfaces](interfaces.md) for the APIs, CLIs, records and diagnostics,
which M shares with B.

## Compatibility notes

ASCII is also valid UTF-8. Keys have no length bound, but YAML limits implicit
keys to 1,024 characters, so longer keys accepted here are not strictly valid
YAML; B inherits this to stay a superset. Entry order is kept by the APIs for
useful round trips, though a YAML mapping's meaning is unordered.

Possible extensions, each needing its own grammar and relationships, include
blank lines, whole-line comments, plain strings and bounded nesting. B
implements several of them. Full YAML is a reference language, not an
implementation target.

Reference: [YAML 1.2.2 specification](https://yaml.org/spec/1.2.2/).
