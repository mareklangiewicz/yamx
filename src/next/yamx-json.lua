-- The YAMX JSON export add-on (#26): to_json(value) serializes the values of
-- yamx.parse(text, from_scalar), never document text (#20). It accepts exactly
-- the typed resolver's value range: tagged maps and sequences, printable-ASCII
-- strings, safe integers, booleans and typed.null. Raw values are strings, so
-- they export as JSON strings with their quotes.
local yamx = require('yamx')
-- require, never dofile: one typed.null for every file (#21).
local typed = require('yamx-typed')
local M = {}

-- Strings and keys are printable ASCII, so only " and \ need escaping.
local function string_of(text) return '"' .. text:gsub('[\\"]', '\\%0') .. '"' end

local function write(value, indent, out)
  local kind = yamx.kind(value)
  if kind then
    if #value == 0 then out[#out + 1] = kind == 'map' and '{}' or '[]'; return end
    local inner = indent .. '  '
    out[#out + 1] = kind == 'map' and '{\n' or '[\n'
    for i, item in ipairs(value) do
      out[#out + 1] = inner
      if kind == 'map' then
        out[#out + 1] = string_of(item[1]) .. ': '
        item = item[2]
      end
      write(item, inner, out)
      out[#out + 1] = i < #value and ',\n' or '\n'
    end
    out[#out + 1] = indent .. (kind == 'map' and '}' or ']')
  elseif type(value) == 'string' then out[#out + 1] = string_of(value)
  elseif value == typed.null then out[#out + 1] = 'null'
  elseif type(value) == 'number' then out[#out + 1] = string.format('%d', value) -- -0 is written 0
  else out[#out + 1] = tostring(value) end
end

-- The core's generate checks do the validation: structure, keys, depth,
-- cycles and the typed range, with preorder node numbers and paths. Its YAML
-- text is discarded.
function M.to_json(value)
  yamx.generate(value, typed.to_scalar)
  local out = {}
  write(value, '', out)
  out[#out + 1] = '\n'
  return table.concat(out)
end

return M
