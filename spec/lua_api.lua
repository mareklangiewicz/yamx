-- Lua API contract of the core (#24), its typed resolver (#25) and JSON
-- export (#26): the untyped view, the per-scalar hook seam, generate checks
-- and native values. Run from the repository root:
--   lua5.1 spec/lua_api.lua (also luajit, lua5.4)
package.path = 'src/?.lua;' .. package.path
local yamx = require('yamx')
local raw = yamx.raw

local function same(actual, expected, label)
  if type(actual) ~= type(expected) or (type(actual) ~= 'table' and actual ~= expected) then
    error((label or '') .. ': expected ' .. tostring(expected) .. ', got ' .. tostring(actual), 2)
  end
  if type(actual) == 'table' then
    if yamx.kind(actual) ~= yamx.kind(expected) then error((label or '') .. ': kinds differ', 2) end
    for i = 1, math.max(#actual, #expected) do same(actual[i], expected[i], (label or '') .. '[' .. i .. ']') end
  end
end
local function fails(code, line, path, f, ...)
  local ok, err = pcall(f, ...)
  if ok then error('expected ' .. code .. ' line ' .. line, 2) end
  if not yamx.is_error(err) or err.code ~= code or err.line ~= line or (path and err.path ~= path) then
    error('expected ' .. code .. ' line ' .. line .. ' at ' .. tostring(path) .. ', got ' .. tostring(err), 2)
  end
  if tostring(err):sub(1, #code + #tostring(line) + 8) ~= code .. ' line ' .. line .. ': ' then
    error('unstable diagnostic prefix: ' .. tostring(err), 2)
  end
end
local function argument_error(f, ...)
  local ok, err = pcall(f, ...)
  if ok or yamx.is_error(err) then error('expected an argument error', 2) end
end
local map, seq = yamx.map, yamx.seq

-- The untyped view: tagged ordered maps of plain strings; no null exists.
local text = 'name: YAMX\nflag: "yes"\nitems:\n  - 3\n  - {}\n  -\n    k: "a\\"b" # c\nempty: []\n'
local value = yamx.parse(text)
same(value, map({ { 'name', 'YAMX' }, { 'flag', '"yes"' },
  { 'items', seq({ '3', map(), map({ { 'k', '"a\\"b"' } }) }) }, { 'empty', seq() } }), 'untyped view')
assert(yamx.validate(text) == nil)
assert(yamx.null == nil, 'null belongs to the typed resolver')

-- The hook sees each scalar once, never keys or empty collections.
local seen = {}
same(yamx.parse('a: x\nb:\n  - "y"\n  - []\n', function(s) seen[#seen + 1] = s; return #s end),
  map({ { 'a', 1 }, { 'b', seq({ 3, seq() }) } }), 'hook values')
same(seen, { 'x', '"y"' }, 'hook calls')

-- A rejection is `return nil, code, message`; the core adds the line and path.
local function no_norway(s) if s == 'NO' then return nil, 'E_SPELLING', 'write "NO"' end return s end
fails('E_SPELLING', 4, 'countries[2]', yamx.parse, 'countries:\n  - GB\n  # comment\n  - NO\n', no_norway)
fails('E_SPELLING', 4, 'a.b[1].c', yamx.parse, 'a:\n  b:\n    -\n      c: NO\n', no_norway)
fails('E_SPELLING', 2, 'top', yamx.parse, 'a: "x"\ntop: "NO"\n',
  function(s) if s == '"NO"' then return nil, 'E_SPELLING', 'no' end return s end, 'M')
-- false is a value, not a rejection; nil without a code is a resolver bug.
same(yamx.parse('a: x\n', function() return false end), map({ { 'a', false } }), 'false value')
argument_error(yamx.parse, 'a: x\n', function() return nil end)

-- Argument errors are Lua errors, not document errors.
argument_error(yamx.parse, 'a: x\n', 'raw')
argument_error(yamx.parse, 'a: x\n', nil, 'X')
argument_error(yamx.parse, 42)
argument_error(yamx.generate, map())
argument_error(yamx.generate, map(), raw)
argument_error(yamx.map, setmetatable({}, {}))

-- Generate: canonical B layout; errors carry preorder node numbers.
local shared = seq({ 'x' })
assert(yamx.generate(map({ { 'a', shared }, { 'b', shared }, { 'c', seq({ map(), seq(), map({ { 'd', '"q"' } }) }) } }),
  raw.to_scalar) == 'a:\n  - x\nb:\n  - x\nc:\n  - {}\n  - []\n  -\n    d: "q"\n')
assert(yamx.generate(seq(), raw.to_scalar) == '[]\n')
assert(yamx.generate(map(), raw.to_scalar) == '{}\n')
fails('E_VALUE', 5, 'b[1]', yamx.generate, map({ { 'a', seq({ 'x' }) }, { 'b', seq({ 5 }) } }), raw.to_scalar)
fails('E_SCALAR', 5, 'b[1]', yamx.generate, map({ { 'a', seq({ 'x' }) }, { 'b', seq({ 'a: b' }) } }), raw.to_scalar)
fails('E_KEY', 3, nil, yamx.generate, map({ { 'a', 'x' }, { 'a"b', 'y' } }), raw.to_scalar)
-- A key outside the plain rule is double-quoted (#22).
assert(yamx.generate(map({ { 'Yes', 'a' }, { '123', map({ { ' x ', 'b' } }) } }), raw.to_scalar)
  == '"Yes": a\n"123":\n  " x ": b\n')
fails('E_DUPLICATE', 3, 'a', yamx.generate, map({ { 'a', 'x' }, { 'a', 'y' } }), raw.to_scalar)
fails('E_SYNTAX', 1, nil, yamx.generate, 'x', raw.to_scalar)
fails('E_SYNTAX', 1, nil, yamx.generate, { 'x' }, raw.to_scalar)
for _, leaf in ipairs({ 0, 1.5, true, false, {}, function() end, coroutine.create(function() end) }) do
  fails('E_VALUE', 2, '[1]', yamx.generate, seq({ leaf }), raw.to_scalar)
end
local cycle = map()
cycle[1] = { 'self', cycle }
fails('E_SYNTAX', 2, 'self', yamx.generate, cycle, raw.to_scalar)
fails('E_SYNTAX', 1, nil, yamx.generate, seq({ 'a', nil, 'c' }), raw.to_scalar)
local extra = seq({ 'a' })
extra.name = 'x'
fails('E_SYNTAX', 1, nil, yamx.generate, extra, raw.to_scalar)
fails('E_SYNTAX', 2, nil, yamx.generate, map({ { 'a' } }), raw.to_scalar)
local deep = 'x'
for _ = 1, 32 do deep = seq({ deep }) end
assert(#yamx.parse(yamx.generate(deep, raw.to_scalar)) == 1)
fails('E_DEPTH', 34, nil, yamx.generate, seq({ deep }), raw.to_scalar)
fails('E_SCALAR', 2, '[1]', yamx.generate, seq({ 'x' }), function() return 'x\ny' end)

-- is_scalar is the one scalar check, per profile.
for _, s in ipairs({ 'x', '-5', 'a:b', 'a#b', '"a b"', '""', '"\\q"', '"\\""', 'C:\\x', '~', "Marek's" }) do
  assert(yamx.is_scalar(s), s)
end
for _, s in ipairs({ '', ' x', 'x ', 'a: b', 'a:', 'a #b', '-', '- x', "'x'", '"x', '"x"y', '"\\"', '[]', '{}',
  '#x', 'x\ty', 'x\ny', '\195\169', 1 }) do
  assert(not yamx.is_scalar(s), tostring(s))
end
assert(yamx.is_scalar('"x"', 'M') and not yamx.is_scalar('x', 'M') and not yamx.is_scalar('"a\\b"', 'M'))
-- UTF-8 only inside a B double-quoted scalar, and only accepted characters (#22).
for _, s in ipairs({ '"caf\195\169"', '"\240\159\152\128"', '"\194\160"', '"\237\159\191\238\128\128\239\191\189"',
  '"\244\143\191\191"' }) do
  assert(yamx.is_scalar(s), s)
end
for _, s in ipairs({ 'caf\195\169', '"\194\133"', '"\194\159"', '"\226\128\168"', '"\226\128\169"', '"\239\187\191"',
  '"\239\191\190"', '"\239\191\191"', '"\237\160\128"', '"\192\128"', '"\224\159\191"', '"\240\143\191\191"',
  '"\244\144\128\128"', '"\245\128\128\128"', '"\195"', '"\128"', '"\195\169\169"', '"a\nb"' }) do
  assert(not yamx.is_scalar(s), s)
end
assert(not yamx.is_scalar('"caf\195\169"', 'M'))
-- unsupported_byte is the one character rule, for documents, strings and records.
assert(yamx.unsupported_byte('a: "caf\195\169 \240\159\152\128"\n') == nil)
assert(yamx.unsupported_byte('a: "caf\195\169"\n', 'document', 'M') == 8)
assert(yamx.unsupported_byte('a\tb') == 2 and yamx.unsupported_byte('a\tb\r', 'string') == nil)
assert(yamx.unsupported_byte('ab\195\169\195') == 5)
-- A record carries any well-formed character; the field checks judge it.
local refused = 'a\194\133\226\128\168\239\187\191\239\191\190'
assert(yamx.unsupported_byte(refused, 'string') == 2)
assert(yamx.unsupported_byte(refused .. '\t', 'record') == nil)
assert(yamx.unsupported_byte('a\27', 'record') == 2 and yamx.unsupported_byte('a\127', 'record') == 2)
assert(yamx.unsupported_byte('a\237\160\128', 'record') == 2 and yamx.unsupported_byte('a\195', 'record') == 2)
assert(yamx.unsupported_byte('a\194\133', 'record', 'M') == 2)
assert(not pcall(yamx.unsupported_byte, 'a', 'document', 'X'))
assert(not pcall(yamx.unsupported_byte, 'a', true))
assert(yamx.generate(map({ { 'a', '"caf\195\169"' } }), raw.to_scalar) == 'a: "caf\195\169"\n')
fails('E_SCALAR', 2, 'a', yamx.generate, map({ { 'a', 'caf\195\169' } }), raw.to_scalar)
fails('E_KEY', 2, nil, yamx.generate, map({ { 'caf\195\169', '"x"' } }), raw.to_scalar)

-- is_plain_key is the plain rule; is_key is what generate can write (#22).
for _, k in ipairs({ '$schema', '/path', 'a.b', 'A-b_c', '_', 'Yesno' }) do assert(yamx.is_plain_key(k), k) end
for _, k in ipairs({ '', 'NO', 'Yes', 'oN', 'Y', 'n', 'NULL', '1a', '.a', '-a', 'a b', 1 }) do
  assert(not yamx.is_plain_key(k), tostring(k))
end
for _, k in ipairs({ '$schema', 'Yes', '123', 'a b', 'a: b # c', ' ', '-', "'" }) do assert(yamx.is_key(k), k) end
for _, k in ipairs({ '', '"a"', 'a\\b', '\195\169', 'a\tb', 'a\nb', 1 }) do assert(not yamx.is_key(k), tostring(k)) end
assert(yamx.is_key('$schema', 'M'))
for _, k in ipairs({ 'Yes', '123', 'a b' }) do assert(not yamx.is_key(k, 'M'), k) end
assert(not pcall(yamx.is_key, 'a', 'X'))

-- YAM(M) shares the untyped view.
value = yamx.parse('name: "yamx"\n$id: ""\n', nil, 'M')
same(value, map({ { 'name', '"yamx"' }, { '$id', '""' } }), 'M view')
assert(yamx.generate(value, raw.to_scalar, 'M') == 'name: "yamx"\n$id: ""\n')
fails('E_SCALAR', 2, 'a', yamx.generate, map({ { 'a', 'plain' } }), raw.to_scalar, 'M')
fails('E_SYNTAX', 2, 'a', yamx.generate, map({ { 'a', map() } }), raw.to_scalar, 'M')
fails('E_EMPTY', 1, nil, yamx.generate, map(), raw.to_scalar, 'M')

-- Typed resolver (#25): spellings and records are in spec/typed_spec.sh;
-- these are the native Lua values.
local typed = require('yamx-typed')
local null = typed.null
value = yamx.parse('a: null\nb: true\nc: -42\nd: YAMX\ne: "123"\nf:\n  - false\n  - "q \\" \\\\"\n', typed.from_scalar)
assert(value[1][2] == null, 'the one null singleton')
same(value, map({ { 'a', null }, { 'b', true }, { 'c', -42 }, { 'd', 'YAMX' }, { 'e', '123' },
  { 'f', seq({ false, 'q " \\' }) } }), 'typed view')
if math.type then assert(math.type(value[3][2]) == 'integer', 'Lua 5.4 reads integers as integers') end
value = yamx.parse('max: 9007199254740991\nmin: -9007199254740991\n', typed.from_scalar)
assert(value[1][2] == 2 ^ 53 - 1 and value[2][2] == 1 - 2 ^ 53, 'the safe range is exact')
for _, text in ipairs({ '0', '-0', '9007199254740991', '-9007199254740991', '999999999999999' }) do
  assert(typed.is_safe_integer_text(text) == true, text)
end
for _, text in ipairs({ '9007199254740992', '-9007199254740993', '10000000000000000' }) do
  assert(typed.is_safe_integer_text(text) == false, text)
end
-- 9007199254740993 rounds to 2^53 as a Lua 5.1 double; the digits are checked first.
fails('E_RANGE', 3, 'a[2]', yamx.parse, 'a:\n  - 1\n  - 9007199254740993\n', typed.from_scalar)
fails('E_SPELLING', 1, 'a', yamx.parse, 'a: No\n', typed.from_scalar)
-- The five escapes, and UTF-8 kept as it is (#22).
value = yamx.parse('a: "1\\n2\\t3\\r4\\\\n"\nb: "caf\195\169"\n', typed.from_scalar)
assert(value[1][2] == '1\n2\t3\r4\\n' and value[2][2] == 'caf\195\169')
for _, escape in ipairs({ '\\N', '\\L', '\\P', '\\0', '\\e', '\\x41', '\\u0041' }) do
  fails('E_ESCAPE', 1, 'a', yamx.parse, 'a: "x' .. escape .. '"\n', typed.from_scalar)
end

assert(yamx.generate(map({ { 'z', -0.0 }, { 'f', 3.0 }, { 'u', null }, { 'q', 'no' } }), typed.to_scalar)
  == 'z: 0\nf: 3\nu: null\nq: "no"\n', 'integral floats are integers; -0 is written 0')
for _, v in ipairs({ 1.5, 0 / 0, math.huge, -math.huge, 2 ^ 53, -2 ^ 53 }) do
  fails('E_RANGE', 4, 'v[1]', yamx.generate, map({ { 'a', 1 }, { 'v', seq({ v }) } }), typed.to_scalar)
end
-- Bytes the core refuses, and controls other than LF, TAB and CR (#22).
for _, v in ipairs({ '\194\133', '\226\128\168', '\239\187\191', '\237\160\128', '\195', '\0', '\27', '\127' }) do
  fails('E_STRING', 2, 'v', yamx.generate, map({ { 'v', v } }), typed.to_scalar)
end
assert(yamx.generate(map({ { 'v', 'a\nb\tc\rd' }, { 'w', 'caf\195\169' }, { 'x', '"\\' } }), typed.to_scalar)
  == 'v: "a\\nb\\tc\\rd"\nw: "caf\195\169"\nx: "\\"\\\\"\n')
for _, v in ipairs({ print, coroutine.create(function() end), io.stdout, {}, setmetatable({}, {}) }) do
  fails('E_VALUE', 2, 'v', yamx.generate, map({ { 'v', v } }), typed.to_scalar)
end
assert(yamx.generate(map({ { 'a', 'x' }, { 'b', '' } }), typed.to_scalar, 'M') == 'a: "x"\nb: ""\n')
for _, v in ipairs({ 1, true, null, 'say "hi"' }) do
  fails('E_SCALAR', 2, 'v', yamx.generate, map({ { 'v', v } }), typed.to_scalar, 'M')
end

-- parse(generate(v)) is v, and generating it again gives the same text.
value = map({ { 'name', 'YAMX' }, { 'home', '$HOME' }, { 'n_', seq({ 0, -1, 2 ^ 53 - 1, true, null }) },
  { 'q', '"a" \\ b' }, { 'e', '' }, { 'nested', seq({ map({ { 'x', 'on' } }), seq() }) } })
local text = yamx.generate(value, typed.to_scalar)
local back = yamx.parse(text, typed.from_scalar)
same(back, value, 'typed round trip')
assert(back[3][2][5] == null)
assert(yamx.generate(back, typed.to_scalar) == text, 'stable after one round')

-- JSON export (#26): format and records are in spec/json_spec.sh.
local json = require('yamx-json')
assert(json.to_json(map({ { 'z', -0.0 }, { 'f', 3.0 }, { 'u', null }, { 'e', seq() }, { 'q', 'a"\\' } }))
  == '{\n  "z": 0,\n  "f": 3,\n  "u": null,\n  "e": [],\n  "q": "a\\"\\\\"\n}\n')
assert(json.to_json(yamx.parse('a: "x"\n')) == '{\n  "a": "\\"x\\""\n}\n', 'raw values are strings')
assert(json.to_json(map()) == '{}\n' and json.to_json(seq()) == '[]\n')
fails('E_RANGE', 4, 'v[1]', json.to_json, map({ { 'a', 1 }, { 'v', seq({ 1.5 }) } }))
fails('E_STRING', 2, 'v', json.to_json, map({ { 'v', '\194\133' } }))
-- UTF-8 raw; LF, TAB and CR escaped (#22).
assert(json.to_json(map({ { 'v', 'a\nb\tc\rd caf\195\169' } })) == '{\n  "v": "a\\nb\\tc\\rd caf\195\169"\n}\n')
fails('E_VALUE', 2, 'v', json.to_json, map({ { 'v', {} } }))
fails('E_DUPLICATE', 3, 'a', json.to_json, map({ { 'a', 1 }, { 'a', 2 } }))
-- The null that to_json knows is the one require('yamx-typed') shares.
local doc = yamx.parse('a: null\nb:\n  - 1\n  - true\n', typed.from_scalar)
assert(json.to_json(doc) == '{\n  "a": null,\n  "b": [\n    1,\n    true\n  ]\n}\n')

print('Lua API contracts passed')
