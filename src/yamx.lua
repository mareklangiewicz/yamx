-- YAMX core parser (#24) with the built-in raw resolver, for YAM(M) and YAM(B).
-- Lua 5.1 syntax; runs on Lua 5.1, LuaJIT and Lua 5.4, with builtins only.
-- parse(text) returns the untyped view: tagged ordered maps of plain strings,
-- each scalar its exact source text. A resolver is a per-scalar hook (#16):
-- parse(text, from_scalar) and generate(value, to_scalar). A hook rejects with
-- `return nil, code, message`; the core adds the line and the path.
-- to_scalar(value, profile) also gets the profile, for is_scalar. Paths name
-- keys and sequence indexes from 1, Lua's own base (JS and shell use 0).
-- @combined-begin
-- Every function takes the profile last, 'M' or 'B', defaulting to B. The
-- standalone files in dist/ have one profile and no profile argument.
-- @combined-end
local M = {}

local error_mt = { __tostring = function(e)
  return e.code .. ' line ' .. e.line .. ': ' .. e.message .. (e.path and (' (at ' .. e.path .. ')') or '')
end }
local function fail(code, line, message, path)
  error(setmetatable({ code = code, line = line, message = message, path = path }, error_mt), 0)
end
function M.is_error(value) return getmetatable(value) == error_mt end

local map_mt, seq_mt = {}, {}
local function tagged(value, mt)
  if value == nil then value = {} end
  if type(value) ~= 'table' or getmetatable(value) ~= nil then
    error('expected an untagged table', 3)
  end
  return setmetatable(value, mt)
end
-- Maps are ordered dense lists of {key, value} pairs; sequences are dense lists.
function M.map(entries) return tagged(entries, map_mt) end
function M.seq(items) return tagged(items, seq_mt) end
function M.kind(value)
  local mt = getmetatable(value)
  if mt == map_mt then return 'map' end
  if mt == seq_mt then return 'seq' end
end

M.raw = {
  from_scalar = function(scalar) return scalar end,
  to_scalar = function(value)
    if type(value) == 'string' then return value end
    return nil, 'E_VALUE', 'the raw resolver writes only strings'
  end,
}

local max_depth = 32
-- 1.1 readers turn these into booleans or null in any case form.
local excluded_keys = { null = true, ['true'] = true, ['false'] = true, yes = true, no = true,
  on = true, off = true, y = true, n = true }
-- The plain key rule; generate writes these keys bare.
function M.is_plain_key(key)
  -- Explicit ranges: %a and %w follow the C library locale.
  return type(key) == 'string' and key:find('^[A-Za-z_$/][A-Za-z0-9_$./%-]*$') ~= nil
    and not excluded_keys[key:lower()]
end
-- @balanced-begin
-- The text a double-quoted key can hold: no escapes, so no " or \ (#22).
local function is_quoted_key_text(key) return key:find('^[\32-\126]+$') ~= nil and not key:find('["\\]') end
-- @balanced-end
-- @combined-begin
local function check_profile(profile)
  if profile == nil then return 'B' end
  if profile ~= 'B' and profile ~= 'M' then error('unknown profile', 3) end
  return profile
end
-- @combined-end
-- Whether generate can write the key: plain, or in B double-quoted.
function M.is_key(key, profile)
  profile = check_profile(profile)
  if M.is_plain_key(key) then return true end
-- @balanced-begin
  if profile == 'B' then return type(key) == 'string' and is_quoted_key_text(key) end
-- @balanced-end
  return false
end
local function show_path(path, extra)
  local out = {}
  local n = #path
  if extra ~= nil then n = n + 1 end
  for i = 1, n do
    local key = i <= #path and path[i] or extra
    if type(key) == 'number' then out[#out + 1] = '[' .. key .. ']'
    else out[#out + 1] = (#out > 0 and '.' or '') .. tostring(key) end
  end
  return table.concat(out)
end

-- Index just past the closing quote, or nil. A backslash consumes the next
-- character; which escape it forms is a resolver's business.
local function quoted_end(text)
  local i = 2
  while true do
    local at = text:find('[\\"]', i)
    if not at then return nil end
    if text:byte(at) == 34 then return at + 1 end
    i = at + 2
  end
end
local indicators = {}
for c in ('?:,[]{}#&*!|>\'"%@`'):gmatch('.') do indicators[c] = true end
local function is_plain(text)
  local first = text:sub(1, 1)
  return not indicators[first] and first ~= ' ' and not (first == '-' and (#text == 1 or text:sub(2, 2) == ' '))
    and not text:find(': ', 1, true) and not text:find(' #', 1, true)
    and text:sub(-1) ~= ':' and text:sub(-1) ~= ' '
end

-- @balanced-begin
-- The length of the UTF-8 character at byte `at` when it is well formed
-- (Unicode table 3-7) and accepted, otherwise nil. Accepted are the code
-- points from U+00A0 that YAML 1.1 and 1.2 both read as one ordinary
-- character: no C1 controls, U+2028, U+2029, U+FEFF, U+FFFE or U+FFFF.
-- Overlong forms, surrogates and code points above U+10FFFF are ill formed.
local function tail(b, low, high) return b ~= nil and b >= (low or 128) and b <= (high or 191) end
-- With any, every well-formed character counts, refused ones included.
local function utf8_length(text, at, any)
  local b1, b2, b3, b4 = text:byte(at, at + 3)
  if b1 >= 194 and b1 <= 223 then
    if tail(b2, (b1 == 194 and not any) and 160 or 128) then return 2 end
  elseif b1 >= 224 and b1 <= 239 then
    if not (tail(b2, b1 == 224 and 160 or 128, b1 == 237 and 159 or 191) and tail(b3)) then return nil end
    local code = (b1 - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
    if any or (code ~= 8232 and code ~= 8233 and code ~= 65279 and code < 65534) then return 3 end
  elseif b1 >= 240 and b1 <= 244 then
    if tail(b2, b1 == 240 and 144 or 128, b1 == 244 and 143 or 191) and tail(b3) and tail(b4) then return 4 end
  end
  return nil
end
-- @balanced-end
-- The one character rule (#22), by context, as in the JS core:
-- 'document' is printable ASCII and LF, and in B the accepted UTF-8
-- characters, which the parser then admits only inside double-quoted
-- scalars; 'string' adds TAB and CR; 'record' also admits every other
-- well-formed character in B, left to the key, scalar and string checks.
-- Returns the byte index where the first unsupported character starts, or nil.
local contexts = { document = '[^\10\32-\126]', string = '[^\9\10\13\32-\126]', record = '[^\9\10\13\32-\126]' }
function M.unsupported_byte(text, context, profile)
  profile = check_profile(profile)
  context = context or 'document'
  local class = contexts[context]
  if not class then error('unknown character context', 2) end
  local at = text:find(class)
-- @balanced-begin
  while at and profile == 'B' do
    local size = utf8_length(text, at, context == 'record')
    if not size then break end
    at = text:find(class, at + size)
  end
-- @balanced-end
  return at
end
local function line_at(text, index)
  local _, count = text:sub(1, index - 1):gsub('\n', '')
  return count + 1
end

-- The one scalar check (#16, #19): generate applies it to every written
-- scalar, and resolvers use it to choose between plain and double-quoted.
function M.is_scalar(text, profile)
  profile = check_profile(profile)
  if type(text) ~= 'string' or text == '' or text:find('\n', 1, true) then return false end
  -- UTF-8 only inside a B double-quoted scalar (#22).
  if profile == 'M' or text:sub(1, 1) ~= '"' then
    if text:find('[^\32-\126]') then return false end
  elseif M.unsupported_byte(text, 'document', profile) then return false end
  if profile == 'M' then return text:find('^"[^"\\]*"$') ~= nil end
  if text:sub(1, 1) == '"' then return quoted_end(text) == #text + 1 end
  return is_plain(text)
end

local function check_text(text, profile)
  if type(text) ~= 'string' then error('expected a string', 3) end
  if #text == 0 then fail('E_EMPTY', 1, 'expected a collection') end
  local bad = M.unsupported_byte(text, 'document', profile)
  if bad then fail('E_CHARACTER', line_at(text, bad), 'unsupported byte') end
  if text:sub(-1) ~= '\n' then fail('E_NEWLINE', line_at(text, #text + 1), 'expected a final LF') end
end
-- @balanced-begin
-- UTF-8 is only for double-quoted scalars; keys, plain scalars and comments
-- stay printable ASCII (#22).
local function check_ascii(text, line)
  if text:find('[^\32-\126]') then fail('E_CHARACTER', line, 'UTF-8 only inside a double-quoted scalar') end
end
-- @balanced-end

-- Trim by scanning bytes once: anchored patterns like '^(.-) *$' rescan long
-- runs of interior spaces.
local function rtrim(text)
  local last = #text
  while last > 0 and text:byte(last) == 32 do last = last - 1 end
  return text:sub(1, last)
end
local function ltrim(text)
  local first = text:find('[^ ]')
  return first and text:sub(first) or ''
end
-- Blank, space-only and comment lines hold no node, and every other line
-- holds exactly one: the root has no line of its own.
local function holds_node(body) return body ~= '' and body:sub(1, 1) ~= '#' end
-- The input line of the nth node after the root, counted from 1 in preorder,
-- for callers that report on nodes after parsing, such as the CLI's records.
function M.node_line(text, n)
  local line = 0
  for raw in (text .. '\n'):gmatch('([^\n]*)\n') do
    line = line + 1
    if holds_node(ltrim(raw)) then
      n = n - 1
      if n == 0 then return line end
    end
  end
  return line
end

-- @balanced-begin
-- The value text starts with a non-space character and has no trailing space.
local function lex_scalar(value, line)
  if value:sub(1, 1) == '"' then
    local finish = quoted_end(value)
    if not finish then fail('E_SYNTAX', line, 'missing closing double quote') end
    if finish <= #value and not value:find('^ +#', finish) then
      fail('E_SYNTAX', line, 'only a comment may follow a closing quote')
    end
    return value:sub(1, finish - 1)
  end
  -- A hash starts a comment only after a space; other hashes are scalar text.
  local hash = value:find(' #', 1, true)
  local scalar = hash and rtrim(value:sub(1, hash - 1)) or value
  if value:sub(1, 1) == "'" then fail('E_SYNTAX', line, 'single-quoted scalars are unsupported') end
  if not is_plain(scalar) then fail('E_SYNTAX', line, 'unsupported plain scalar; double-quote it') end
  return scalar
end
local function empty_collection(text)
  local open = text:sub(1, 2)
  if (open == '{}' or open == '[]') and (#text == 2 or text:find('^ +#', 3)) then
    return open == '{}' and M.map() or M.seq()
  end
end

-- @balanced-end
-- Run a resolver hook: `nil, code, message` gets the line and the path.
local function run_hook(hook, input, line, path, key, profile)
  local value, code, message = hook(input, profile)
  if value == nil then
    if type(code) ~= 'string' then error('a resolver returned nil without an error code', 0) end
    fail(code, line, tostring(message), show_path(path, key))
  end
  return value
end
local function resolve(from_scalar, scalar, line, path, key)
  if not from_scalar then return scalar end
  return run_hook(from_scalar, scalar, line, path, key)
end

local function lines_of(text)
  local start = 1
  return function()
    if start > #text then return nil end
    local finish = text:find('\n', start, true)
    local body = text:sub(start, finish - 1)
    start = finish + 1
    return body
  end
end

-- @minimal-begin
local function parse_minimal(text, from_scalar)
  local root, seen, line = M.map(), {}, 0
  for body in lines_of(text) do
    line = line + 1
    local colon = body:find(':', 1, true)
    local scalar = colon and body:sub(colon + 2)
    if not colon or body:sub(colon + 1, colon + 1) ~= ' ' or not scalar:find('^"[^"\\]*"$') then
      fail('E_SYNTAX', line, 'expected key: "value" without \\ or " inside')
    end
    local key = body:sub(1, colon - 1)
    if not M.is_plain_key(key) then fail('E_KEY', line, 'unsupported key') end
    if seen[key] then fail('E_DUPLICATE', line, 'duplicate mapping key') end
    seen[key] = true
    root[#root + 1] = { key, resolve(from_scalar, scalar, line, {}, key) }
  end
  return root
end

-- @minimal-end
-- @balanced-begin
-- One pass over lines with a stack of open collections, one per depth.
local function parse_balanced(text, from_scalar)
  local stack, line = {}, 0
  local root, root_empty, pending
  local top = -1 -- deepest open collection depth in stack
  for raw in lines_of(text) do
    line = line + 1
    local trimmed = rtrim(raw)
    local body = ltrim(trimmed)
    -- Only a line with UTF-8 needs the checks of where it may appear (#22).
    local non_ascii = body:find('[^\32-\126]') ~= nil
    if non_ascii and not holds_node(body) then check_ascii(body, line) end
    if holds_node(body) then
      local indent = #trimmed - #body
      if indent % 2 == 1 then fail('E_SYNTAX', line, 'expected two-space indentation') end
      local depth = indent / 2 + 1
      if depth > max_depth then fail('E_DEPTH', line, 'maximum depth is 32') end
      local kind = (body == '-' or body:sub(1, 2) == '- ') and 'seq' or 'map'
      local empty_root = false
      if root == nil then
        if indent > 0 then fail('E_SYNTAX', line, 'root must start at column 1') end
        root = empty_collection(body)
        if root then root_empty, empty_root = true, true
        else
          root = kind == 'map' and M.map() or M.seq()
          stack[0] = { kind = kind, node = root, path = {}, keys = {} }
          top = 0
        end
      elseif root_empty then fail('E_SYNTAX', line, 'content after an empty root') end
      if not empty_root then
        if pending then
          if depth ~= pending.depth + 1 then fail('E_SYNTAX', line, 'expected an indented child collection') end
          local node = kind == 'map' and M.map() or M.seq()
          pending.fill(node)
          stack[pending.depth] = { kind = kind, node = node, path = pending.path, keys = {} }
          top = pending.depth
          pending = nil
        elseif depth > top + 1 then fail('E_SYNTAX', line, 'unexpected indentation') end
        top = depth - 1
        local frame = stack[top]
        if frame.kind ~= kind then fail('E_SYNTAX', line, 'mixed collection kinds') end
        local node = frame.node
        local key, value
        if kind == 'seq' then
          key = #node + 1
          value = ltrim(body:sub(2))
        else
          local colon
          local quoted = body:sub(1, 1) == '"'
          if quoted then
            -- A quoted key ends at the next quote, which the colon must follow.
            local close = body:find('"', 2, true)
            colon = close and close + 1
            key = close and body:sub(2, close - 1)
            if non_ascii and close then check_ascii(key, line) end
            if not close or body:sub(colon, colon) ~= ':' or not is_quoted_key_text(key) then
              fail('E_KEY', line, 'unsupported quoted key')
            end
          else
            colon = body:find(':', 1, true)
            if not colon then fail('E_SYNTAX', line, 'expected key: value') end
            key = body:sub(1, colon - 1)
            if non_ascii then check_ascii(key, line) end
          end
          value = body:sub(colon + 1)
          if value ~= '' and value:sub(1, 1) ~= ' ' then fail('E_SYNTAX', line, 'expected a space after the colon') end
          if not quoted and not M.is_plain_key(key) then fail('E_KEY', line, 'unsupported key') end
          if frame.keys[key] then fail('E_DUPLICATE', line, 'duplicate mapping key') end
          frame.keys[key] = true
          value = ltrim(value)
        end
        if non_ascii then
          -- Everything after a closing quote, or the whole value, stays ASCII.
          local finish = 1
          if value:sub(1, 1) == '"' then finish = quoted_end(value) end
          if finish then check_ascii(value:sub(finish), line) end
        end
        local slot = #node + 1
        if value == '' or value:sub(1, 1) == '#' then
          -- Reserve the slot now so the child keeps its position in the parent.
          local path = {}
          for i = 1, #frame.path do path[i] = frame.path[i] end
          path[#path + 1] = key
          local fill
          if kind == 'map' then
            node[slot] = { key, false }
            fill = function(child) node[slot][2] = child end
          else
            node[slot] = false
            fill = function(child) node[slot] = child end
          end
          pending = { depth = depth, path = path, line = line, fill = fill }
        else
          local child = empty_collection(value)
          if not child then child = resolve(from_scalar, lex_scalar(value, line), line, frame.path, key) end
          node[slot] = kind == 'map' and { key, child } or child
        end
      end
    end
  end
  if pending then fail('E_SYNTAX', pending.line, 'missing child collection') end
  if root == nil then fail('E_EMPTY', 1, 'expected a collection') end
  return root
end

-- @balanced-end
function M.parse(text, from_scalar, profile)
  profile = check_profile(profile)
  if from_scalar ~= nil and type(from_scalar) ~= 'function' then error('from_scalar must be a function', 2) end
  check_text(text, profile)
-- @minimal-begin
  if profile == 'M' then return parse_minimal(text, from_scalar) end
-- @minimal-end
-- @balanced-begin
  return parse_balanced(text, from_scalar)
-- @balanced-end
end
-- Validation is parsing with the same grammar, discarding the result.
function M.validate(text, from_scalar, profile) M.parse(text, from_scalar, profile) end

-- Reject holes and extra fields without relying on Lua's undefined # result
-- for sparse tables, or invoking caller metamethods. Work is proportional to size.
local function dense(value)
  local count, largest = 0, 0
  for key in next, value do
    if type(key) ~= 'number' or key < 1 or key % 1 ~= 0 then return nil end
    count = count + 1
    if key > largest then largest = key end
  end
  if largest ~= count then return nil end
  return count
end

-- Errors carry preorder node numbers, counting the root as 1; that equals the
-- record line of the shell transport.
function M.generate(value, to_scalar, profile)
  profile = check_profile(profile)
  if type(to_scalar) ~= 'function' then error('generate requires a to_scalar function', 2) end
  local out, path, ancestors, count = {}, {}, {}, 0
  local function scalar(leaf, line)
    local text = run_hook(to_scalar, leaf, line, path, nil, profile)
    if not M.is_scalar(text, profile) then
      fail('E_SCALAR', line, 'the resolver wrote an invalid scalar', show_path(path))
    end
    return text
  end
  local function visit(node, depth, prefix)
    count = count + 1
    local line = count
    if depth > max_depth then fail('E_DEPTH', line, 'maximum depth is 32', show_path(path)) end
    local kind = M.kind(node)
    if not kind then
      if depth == 0 then fail('E_SYNTAX', line, 'the root must be a tagged map or sequence') end
      out[#out + 1] = prefix .. ' ' .. scalar(node, line)
      return
    end
    if profile == 'M' and depth > 0 then fail('E_SYNTAX', line, 'YAM(M) values are scalars', show_path(path)) end
    if profile == 'M' and kind ~= 'map' then fail('E_SYNTAX', line, 'the YAM(M) root is a map') end
    if ancestors[node] then fail('E_SYNTAX', line, 'cyclic collection', show_path(path)) end
    local size = dense(node)
    if not size then fail('E_SYNTAX', line, 'expected a dense list without extra fields', show_path(path)) end
    if size == 0 then
      if profile == 'M' then fail('E_EMPTY', line, 'expected at least one entry') end
      out[#out + 1] = prefix .. (depth > 0 and ' ' or '') .. (kind == 'map' and '{}' or '[]')
      return
    end
    if depth > 0 then out[#out + 1] = prefix end
    local indent = string.rep('  ', depth)
    ancestors[node] = true
    local seen = {}
    for i = 1, size do
      local item = rawget(node, i)
      if kind == 'map' then
        if type(item) ~= 'table' or getmetatable(item) ~= nil or dense(item) ~= 2 then
          fail('E_SYNTAX', count + 1, 'expected a {key, value} pair', show_path(path))
        end
        local key = rawget(item, 1)
        if not M.is_key(key, profile) then fail('E_KEY', count + 1, 'unsupported key', show_path(path, tostring(key))) end
        path[#path + 1] = key
        if seen[key] then fail('E_DUPLICATE', count + 1, 'duplicate mapping key', show_path(path)) end
        seen[key] = true
        visit(rawget(item, 2), depth + 1, indent .. (M.is_plain_key(key) and key or '"' .. key .. '"') .. ':')
      else
        path[#path + 1] = i
        visit(item, depth + 1, indent .. '-')
      end
      path[#path] = nil
    end
    ancestors[node] = nil
  end
  visit(value, 0, '')
  return table.concat(out, '\n') .. '\n'
end

return M
