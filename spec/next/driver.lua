-- Test harness only (the CLIs come with #27): drives src/next/yamx.lua with
-- the shell library's operations, so one ShellSpec suite covers all three
-- languages. Records use the default `|` separator.
--   lua spec/next/driver.lua [--profile M|B] validate|parse|generate FILE
package.path = 'src/next/?.lua;' .. package.path
local yamx = require('yamx')

local profile, operation, file = 'B', arg[1], arg[2]
if arg[1] == '--profile' then profile, operation, file = arg[2], arg[3], arg[4] end
local handle = assert(io.open(file, 'rb'))
local text = handle:read('*a')
handle:close()

local function records(root)
  local out = {}
  local function visit(node, depth, key)
    local kind = yamx.kind(node) or 'scalar'
    out[#out + 1] = depth .. '|' .. kind .. '|' .. key .. '|' .. (kind == 'scalar' and node or '') .. '\n'
    for _, item in ipairs(kind ~= 'scalar' and node or {}) do
      if kind == 'map' then visit(item[2], depth + 1, item[1]) else visit(item, depth + 1, '') end
    end
  end
  visit(root, 0, '')
  return table.concat(out)
end
-- Well-formed records only; record-level checks are the shell library's.
-- Kinds other than map, seq and scalar become untagged tables, which raw rejects.
local function tree(records)
  local stack = {}
  for record in records:gmatch('([^\n]*)\n') do
    local depth, kind, key, rest = record:match('^(%d+)|([^|]*)|([^|]*)|(.*)$')
    depth = tonumber(depth)
    local node
    if kind == 'map' then node = yamx.map()
    elseif kind == 'seq' then node = yamx.seq()
    elseif kind == 'scalar' then node = rest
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
  if operation == 'validate' then return yamx.validate(text, nil, profile) end
  if operation == 'parse' then return io.write(records(yamx.parse(text, nil, profile))) end
  if operation == 'generate' then return io.write(yamx.generate(tree(text), yamx.raw.to_scalar, profile)) end
  error('unknown operation: ' .. tostring(operation))
end)
if not ok then
  if not yamx.is_error(result) then error(result, 0) end
  io.stderr:write(tostring(result), '\n')
  os.exit(1)
end
