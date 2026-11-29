# Lua implementation

`yamx.lua`, `yamx-typed.lua`, `yamx-json.lua` and `yamx-cli.lua` are an
independent, dependency-free Lua implementation. Lua 5.1, LuaJIT and Lua 5.4
are required test targets; the files use Lua 5.1 syntax and builtins only,
and never evaluate input as code. They do not depend on luagnd or call the
shell or JS implementations.

## Loading

The files load each other with `require` only, never `dofile` (#21). The
typed resolver owns the one `null` value; the JSON add-on gets it through
`require('yamx-typed')`, so a second copy loaded with `dofile` would hold a
different `null` that JSON export rejects. Put the files' directory on
`package.path`:

```lua
package.path = './?.lua;' .. package.path
local yamx = require('yamx')
local typed = require('yamx-typed')
local json = require('yamx-json')

local value = yamx.parse('name: YAMX\nport: 8080\nproxy: null\n', typed.from_scalar)
assert(value[1][2] == 'YAMX' and value[2][2] == 8080 and value[3][2] == typed.null)
assert(yamx.generate(value, typed.to_scalar) == 'name: YAMX\nport: 8080\nproxy: null\n')
io.write(json.to_json(value))
```

The CLI adds its own directory to `package.path`, so it works from any
directory. Copy the files from [`dist/minimal`](../dist/minimal) or
[`dist/balanced`](../dist/balanced); see [copy and run](distributions.md#copy-and-run).

## Values

- Maps are tagged, ordered dense lists of `{key, value}` pairs, not
  key-indexed tables; sequences are tagged dense lists. `yamx.map(entries)`
  and `yamx.seq(items)` tag an untagged table in place, or create an empty
  one. `yamx.kind(value)` returns `'map'`, `'seq'` or nil. Tags keep empty
  collections apart.
- In the untyped view every scalar is a Lua string, its exact source text.
  The core has no `null`: `yamx.null` is nil.
- Typed values are strings, booleans, integers and `typed.null`. Lua `nil` is
  not a value, since it removes table entries. The integer range is
  ±(2^53−1), exact in Lua 5.1 and LuaJIT doubles; it is checked on the digits
  before `tonumber`, and Lua 5.4 gets integer subtypes. `-0` and integral
  floats such as `3.0` are written as integers (`0`, `3`), and read back as
  integers ([typed](typed.md)).

`generate` rejects untagged tables, holes and extra fields, malformed pairs,
invalid and duplicate keys, cycles, values the resolver cannot write and
excessive depth. Shared subtrees without cycles are allowed.

## Functions and errors

`parse(text, from_scalar, profile)`, `validate(text, from_scalar, profile)`,
`generate(value, to_scalar, profile)`, `is_scalar(text, profile)`,
`is_key(key, profile)`, `is_plain_key(key)` and `node_line(text, n)` match the
[JS API](interfaces.md#javascript). `unsupported_byte(text, context, profile)`
matches `unsupportedCharacter` but returns the 1-based byte index where the
first refused character starts, or `nil`. `yamx.raw` is the
built-in raw resolver. The profile comes last and defaults to B; the
standalone files take none. A resolver rejects with
`return nil, code, message`; returning `nil` without a code is a resolver bug,
raised as an ordinary error.

Invalid documents and values raise error tables with `code`, `line`,
`message` and, when known, `path`; `tostring(err)` gives the common diagnostic
form and `yamx.is_error(err)` tells them from ordinary Lua errors, which are
raised for wrong arguments. Paths name keys and sequence indexes from 1,
Lua's own base, where JS and shell count from 0.

```lua
local ok, err = pcall(yamx.parse, "a: 'x'\n")
assert(not ok and yamx.is_error(err) and err.code == 'E_SYNTAX' and err.line == 1)
```

## CLI

`lua yamx-cli.lua [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C]
validate|parse|generate|json FILE|-` has the shared [CLI contract](interfaces.md#clis).
A user resolver is a Lua file returning a table with `from_scalar` and
`to_scalar`. Standard Lua has no stat API, so the CLI also needs POSIX
`sh`/`test` for `test -f`, with every path byte shell-quoted. It buffers
checked output and reports a failed write or flush as `E_IO`.

## Focused checks

```sh
lua5.1 spec/lua_api.lua
YAMX_IMPL=lua YAMX_LUA=luajit shellspec spec
sh scripts/check.sh
```

The gate runs both under Lua 5.1, LuaJIT and Lua 5.4; mutation and scaling
checks include Lua too. See [quality discipline](quality.md).
