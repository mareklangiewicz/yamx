-- Test harness only (the CLIs come with #27): drives src/next/yamx.lua with
-- the shell library's operations, so one ShellSpec suite covers all three
-- languages. Records use the default `|` separator; typed values become the
-- shell typed resolver's records (str, int, bool and null).
-- json reads records of every kind, as yamx_json does.
--   lua spec/next/driver.lua [--profile M|B] [--resolver typed] validate|parse|generate|json FILE
package.path = 'src/next/?.lua;' .. package.path
local yamx = require('yamx')
local typed = require('yamx-typed')
local json = require('yamx-json')

local options, i = { ['--profile'] = 'B', ['--resolver'] = 'raw' }, 1
while options[arg[i]] do options[arg[i]], i = arg[i + 1], i + 2 end
local profile, operation, file = options['--profile'], arg[i], arg[i + 1]
local resolver = options['--resolver'] == 'typed' and typed or yamx.raw
local from_scalar = resolver ~= yamx.raw and resolver.from_scalar or nil
local plain = resolver == yamx.raw and 'scalar' or 'str'
local handle = assert(io.open(file, 'rb'))
local text = handle:read('*a')
handle:close()

local function leaf_kind(value)
  if type(value) == 'string' then return plain end
  if value == typed.null then return 'null' end
  return ({ number = 'int', boolean = 'bool' })[type(value)]
end
local function records(root)
  local out = {}
  local function visit(node, depth, key)
    local kind = yamx.kind(node)
    local text = ''
    if not kind then
      kind = leaf_kind(node)
      if kind == 'int' then text = string.format('%d', node)
      elseif kind ~= 'null' then text = tostring(node) end
    end
    out[#out + 1] = depth .. '|' .. kind .. '|' .. key .. '|' .. text .. '\n'
    for _, item in ipairs((kind == 'map' or kind == 'seq') and node or {}) do
      if kind == 'map' then visit(item[2], depth + 1, item[1]) else visit(item, depth + 1, '') end
    end
  end
  visit(root, 0, '')
  return table.concat(out)
end
-- Well-formed records only; record-level checks are the shell library's.
-- Leaf kinds the operation does not read become untagged tables, which every
-- resolver and to_json reject.
local decoders = { scalar = tostring, str = tostring, int = tonumber,
  bool = function(text) return text == 'true' end, null = function() return typed.null end }
local kinds = {}
for _, kind in ipairs(operation == 'json' and { 'scalar', 'str', 'int', 'bool', 'null' }
  or resolver == yamx.raw and { 'scalar' } or { 'str', 'int', 'bool', 'null' }) do kinds[kind] = true end
local function tree(records)
  local stack = {}
  for record in records:gmatch('([^\n]*)\n') do
    local depth, kind, key, rest = record:match('^(%d+)|([^|]*)|([^|]*)|(.*)$')
    depth = tonumber(depth)
    local node
    if kind == 'map' then node = yamx.map()
    elseif kind == 'seq' then node = yamx.seq()
    elseif kinds[kind] then node = decoders[kind](rest)
    else node = { kind = kind, value = rest } end
    if depth > 0 then
      local parent = stack[depth - 1]
      parent[#parent + 1] = yamx.kind(parent) == 'map' and { key, node } or node
    end
    stack[depth] = node
  end
  return stack[0]
end

local ok, result = pcall(function()
  if operation == 'validate' then return yamx.validate(text, from_scalar, profile) end
  if operation == 'parse' then return io.write(records(yamx.parse(text, from_scalar, profile))) end
  if operation == 'json' then return io.write(json.to_json(tree(text))) end
  if operation == 'generate' then return io.write(yamx.generate(tree(text), resolver.to_scalar, profile)) end
  error('unknown operation: ' .. tostring(operation))
end)
if not ok then
  if not yamx.is_error(result) then error(result, 0) end
  io.stderr:write(tostring(result), '\n')
  os.exit(1)
end
