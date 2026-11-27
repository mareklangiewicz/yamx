-- Lua API contract of the next core (#24): the untyped view, the per-scalar
-- hook seam and generate checks. Run from the repository root:
--   lua5.1 spec/next/lua_api.lua (also luajit, lua5.4)
package.path = 'src/next/?.lua;' .. package.path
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
fails('E_KEY', 3, nil, yamx.generate, map({ { 'a', 'x' }, { 'Yes', 'y' } }), raw.to_scalar)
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
for _, k in ipairs({ '$schema', '/path', 'a.b', 'A-b_c', '_', 'Yesno' }) do assert(yamx.is_key(k), k) end
for _, k in ipairs({ '', 'NO', 'Yes', 'oN', 'Y', 'n', 'NULL', '1a', '.a', '-a', 'a b', 1 }) do
  assert(not yamx.is_key(k), tostring(k))
end

-- YAM(M) shares the untyped view.
value = yamx.parse('name: "yamx"\n$id: ""\n', nil, 'M')
same(value, map({ { 'name', '"yamx"' }, { '$id', '""' } }), 'M view')
assert(yamx.generate(value, raw.to_scalar, 'M') == 'name: "yamx"\n$id: ""\n')
fails('E_SCALAR', 2, 'a', yamx.generate, map({ { 'a', 'plain' } }), raw.to_scalar, 'M')
fails('E_SYNTAX', 2, 'a', yamx.generate, map({ { 'a', map() } }), raw.to_scalar, 'M')
fails('E_EMPTY', 1, nil, yamx.generate, map(), raw.to_scalar, 'M')

print('Next core Lua API contracts passed')
