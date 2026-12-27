-- The YAMX typed resolver (#25): yamx.parse(text, typed.from_scalar) and
-- yamx.generate(value, typed.to_scalar). It reads only spellings that common
-- YAML 1.1 and 1.2 readers all read the same way (#18); values are strings,
-- booleans, integers and the typed.null singleton. A string holds the bytes
-- the core accepts, plus LF, TAB and CR (#22).
local yamx = require('yamx')
local M = {}
local byte, find, lower, sub = string.byte, string.find, string.lower, string.sub

-- The one null: require('yamx-typed') everywhere, so every file shares it.
M.null = setmetatable({}, { __tostring = function() return 'yamx-typed.null' end })

local words = { null = M.null, ['true'] = true, ['false'] = false }
-- 1.1 readers turn these into booleans or null in any case form.
local excluded = { null = true, ['true'] = true, ['false'] = true, yes = true, no = true,
  on = true, off = true, y = true, n = true }
-- A plain scalar reads as itself exactly when this holds; the words null, true
-- and false are excluded, and integers never start with a letter, _ or /.
local function plain_string(text)
  return find(text, '^[A-Za-z_/]') ~= nil and (#text > 5 or not excluded[lower(text)])
end
-- Whether an integer spelling, with an optional `-`, is within +-(2^53-1).
-- It checks the digits, before tonumber can round a Lua 5.1 double; the CLI's
-- record reader uses it too.
function M.is_safe_integer_text(text)
  local digits = text:gsub('^%-', '')
  return #digits < 16 or (#digits == 16 and digits <= '9007199254740991')
end

-- A double-quoted scalar is a string. The core guarantees that every
-- backslash has a following character, so pairs decode left to right. The
-- other YAML escapes wait for a real need (#22).
local decoded = { ['"'] = '"', ['\\'] = '\\', n = '\n', t = '\t', r = '\r' }
local encoded = {}
for escape, c in pairs(decoded) do encoded[c] = '\\' .. escape end
local function decode(scalar)
  if not find(scalar, '\\', 1, true) then return sub(scalar, 2, -2) end
  local bad = false
  local text = scalar:sub(2, -2):gsub('\\(.)', function(c)
    local d = decoded[c]
    if not d then bad = true end
    return d
  end)
  if bad then return nil, 'E_ESCAPE', 'only \\" \\\\ \\n \\t and \\r are escapes' end
  return text
end

function M.from_scalar(scalar)
  if byte(scalar) == 34 then return decode(scalar) end
  local word = words[scalar]
  if word ~= nil then return word end
  if plain_string(scalar) then return scalar end
  -- Explicit ranges throughout: %a and %d follow the C library locale.
  if scalar == '0' or scalar:find('^%-?[1-9][0-9]*$') then
    if not M.is_safe_integer_text(scalar) then return nil, 'E_RANGE', 'integers are limited to +-(2^53-1)' end
    return tonumber(scalar)
  end
  if scalar == '-0' then return nil, 'E_RANGE', '-0 is not an integer in every reader' end
  return nil, 'E_SPELLING', 'unsupported plain spelling; double-quote a string'
end

local limit = 2 ^ 53 - 1
-- Strings are written plain when they read back the same, otherwise
-- double-quoted with UTF-8 raw and only the five escapes; the core checks the
-- result again.
function M.to_scalar(value, profile)
  if value == M.null then return 'null' end
  local kind = type(value)
  if kind == 'boolean' then return tostring(value) end
  if kind == 'number' then
    -- Integral floats count as integers, as in Lua 5.1; -0 is written 0.
    if value ~= value or value % 1 ~= 0 or value > limit or value < -limit then
      return nil, 'E_RANGE', 'numbers are integers within +-(2^53-1)'
    end
    return string.format('%d', value)
  end
  if kind ~= 'string' then return nil, 'E_VALUE', 'typed values are strings, booleans, typed.null and integers' end
  if yamx.unsupported_byte(value, 'string') then
    return nil, 'E_STRING', 'strings hold LF, TAB, CR and the characters the core accepts'
  end
  if yamx.is_scalar(value, profile) and plain_string(value) then return value end
  return '"' .. value:gsub('[\\"\n\t\r]', encoded) .. '"'
end

return M
