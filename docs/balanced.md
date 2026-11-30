# YAM(B) — Balanced

YAM(B) bundles block collections, plain and double-quoted scalars, and comments,
while keeping parsing line-oriented. It is a strict language superset of
[YAM(M)](minimal.md): every Minimal document is a B document with the same
untyped view. B is the default of the combined interfaces under `src/`; M is
selected explicitly. YAMX is experimental: grammars can change with their
implementations and executable specifications, without formal migrations.

This page defines what the **core parser** accepts and the **untyped view** it
returns, where every scalar is its exact source text. What a scalar means is a
resolver's business: the [typed resolver](typed.md) reads strings, integers,
booleans and null, and the raw resolver keeps the text. See
[interfaces](interfaces.md) for the APIs, CLIs and records.

To use B without the rest of the repository, copy the files you need from
[`dist/balanced`](../dist/balanced); see [copy a file](../README.md#copy-a-file).

## Bytes

Input is printable ASCII (0x20–0x7E) and LF, with a required final LF.
Inside double-quoted scalars, and only there, B also accepts well-formed UTF-8
for the code points from U+00A0 that YAML 1.1 and 1.2 both read as one
ordinary character. That excludes C1 controls, U+2028 and U+2029 (YAML 1.1
line breaks), U+FEFF, U+FFFE, U+FFFF and surrogates (#22).

TAB, CR, NUL, DEL and other control bytes, malformed or excluded UTF-8, a BOM,
and any non-ASCII byte in a key, plain scalar, comment or indentation are
rejected with `E_CHARACTER` on their line. A missing final LF is `E_NEWLINE`;
empty or comment-only input is `E_EMPTY`. There is no document marker or
directive.

## Collections and layout

- One root mapping or sequence, starting at column 1. Root scalars are excluded.
- A mapping entry is `key: value` or `key:` followed by an indented child
  collection. A sequence item is `- value` or `-` followed by one. One or more
  spaces separate the indicator from an inline value.
- Child collections indent exactly two spaces. All entries of a collection have
  the same indentation and kind. Inline nonempty collections, compact sequence
  mappings (`- name: value`) and indentless sequences are excluded; use a bare
  `-` and a child block.
- `{}` and `[]` are the only flow forms, for empty collections, as an inline
  value or as the whole root. An explicit empty collection cannot gain
  children. A bare `key:` or `-` needs a child collection; it never means null.
- Nodes have depth 0 at the root and at most 32 parent edges (`E_DEPTH`).
- Blank lines, space-only lines and whole-line comments are ignored. A `#`
  preceded by a space starts an inline comment outside double quotes.
  Trailing spaces are ignored outside double quotes.

```yaml
# A block mapping containing a sequence of mappings
name: YAMX
active: true
retries: 3
optional: null
items:
  -
    name: "Marek's tools"
    url: https://example.org/a#fragment # a URL, then a comment
    labels:
      - shell
      - portable
empty: {}
```

## Keys

Keys are fixed by the core: they never go through a resolver. A key is plain
or double-quoted.

- A plain key's first character is `[A-Za-z_$/]`; the rest are `[A-Za-z0-9_$./-]`.
  This admits JSON Schema keywords such as `$ref` and paths such as `/api`.
- `null`, `true`, `false`, `yes`, `no`, `on`, `off`, `y` and `n` are excluded
  as plain keys in any case form, because YAML 1.1 readers turn them into
  booleans or null.
- A double-quoted key is `"…"` holding one or more printable ASCII
  characters other than `"` and `\`. There are no escapes, so the key is the
  text between the quotes: `"123"`, `"notepad++"` and `"a b"` are keys, and
  `"a"` is the same key as `a`. An excluded word is allowed when quoted:
  `"yes"` is the key `yes`.
- Keys are unique within each mapping by their text (`E_DUPLICATE`), never
  across mappings.
- Other keys, such as the empty `""`, are `E_KEY`. Keys currently have no length bound; YAML limits
  implicit keys to 1,024 characters, so longer keys accepted here are not
  strictly valid YAML. M has the same known limitation.

## Scalars

The core finds where each scalar starts and ends and never judges its
spelling: `True`, `0x1F`, `.inf` and `~` are all scalars in the untyped view.

- **Plain** scalars start with any printable character other than a space or
  one of the YAML indicators `? : , [ ] { } # & * ! | > ' " % @` and the
  backtick; `-` starts one only before a non-space. A plain scalar cannot
  contain `: `, ends before a ` #` comment, cannot end in `:`, and loses its
  trailing spaces.
- **Double-quoted** scalars are one line and may hold the UTF-8 above. A
  `\` consumes the next character, and the first other `"` closes the
  scalar; nothing is decoded. Only spaces and a comment may follow the
  closing quote.
- Single-quoted, literal, folded and multiline scalars, tags, anchors, aliases
  and merge keys are unsupported (`E_SYNTAX`).

The untyped view keeps each scalar as its exact text, quotes and escapes
included: `quoted: "a\"b"` holds the five characters `"a\"b"`.

## Generation

`generate` writes the canonical layout: two-space indentation, `key: scalar`,
`key:` before a child collection, `- scalar`, `-` before one, and `{}`/`[]` for
empty collections. A key is written plain when it matches the plain rule,
otherwise double-quoted when it can be, otherwise it is `E_KEY`; this does
not depend on the resolver. Comments, blank lines and extra spaces are not data, so
they are not kept. A resolver turns each value into a scalar, and the core
checks every written scalar with the same rules as parsing (`E_SCALAR`): raw
output is therefore exactly as valid as its input. Mapping order is kept,
though a YAML mapping's meaning is unordered.

## Costs

Every implementation parses in one pass over lines with a stack of open
collections, one per depth, and runs the resolver hook inside that pass.
Duplicate keys use per-mapping sets in JS and Lua; the shell core keeps an
open mapping's keys in a few buckets named by a cheap digest of each key,
compares whole keys there, and drops the buckets when the mapping closes. The
character rule is one forward scan in JS and Lua. The shell matches each line
against byte classes, and inside double quotes splits once on continuation
bytes to check UTF-8 structure (zsh only partly; see ADR 0001). Long plain
and quoted keys and values, dense UTF-8, escape runs and space runs are
measured by the scaling driver.
See [quality discipline](quality.md#complexity-and-resource-discipline).

The [YAML 1.2.2 specification](https://yaml.org/spec/1.2.2/) defines the
reference syntax; B defines its own accepted subset, and the gate checks
scalar boundaries against an independent YAML 1.2 reader.
