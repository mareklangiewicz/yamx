-- PROTOTYPE, throwaway (yamx #16): shape C (resolver object) in Lua.
-- Run: lua5.1 seam.lua; luajit seam.lua; lua5.4 seam.lua
-- Questions it answers for Lua:
--   * what the untyped view looks like (tagged ordered maps of plain strings);
--   * where yamx.null and the integer range go (into the typed resolver file);
--   * how a resolver reports an error without knowing lines (return nil, code, msg).

-------------------------------------------------------------------- core (yamx.lua)
local core = {}
local MAP, SEQ = {}, {}
local function map(t) return setmetatable(t or {}, MAP) end
local function seq(t) return setmetatable(t or {}, SEQ) end
core.map, core.seq = map, seq
function core.kind(v)
  local mt = type(v) == 'table' and getmetatable(v)
  return mt == MAP and 'map' or mt == SEQ and 'seq' or nil
end

local function fail(code, line, msg, path)
  error({ code = code, line = line, path = path, message = msg }, 0)
end
local NOT_KEYS = { ['true'] = 1, ['false'] = 1, null = 1, yes = 1, no = 1, on = 1, off = 1, y = 1, n = 1 }
local function check_key(k, line)
  if not k:match('^[a-z_][a-z0-9_%-]*$') or NOT_KEYS[k] then fail('E_KEY', line, 'bad key ' .. k) end
end

local function token(rest, line)
  if rest:sub(1, 1) == '"' then
    local i = 2
    while i <= #rest and rest:sub(i, i) ~= '"' do
      if rest:sub(i, i) == '\\' then i = i + 1 end
      i = i + 1
    end
    if i > #rest then fail('E_SYNTAX', line, 'missing closing double quote') end
    local after = rest:sub(i + 1)
    if after ~= '' and not after:match('^ +#') and not after:match('^ +$') then
      fail('E_SYNTAX', line, 'only a comment may follow a closing quote')
    end
    return rest:sub(1, i)
  end
  if rest:match('^[?:,%[%]{}#&*!|>\'"%%@`]') then fail('E_SYNTAX', line, 'bad first character') end
  local hash = rest:find(' #', 1, true)
  local t = (hash and rest:sub(1, hash - 1) or rest):match('^(.-) *$')
  if t:find(': ', 1, true) or t:sub(-1) == ':' then fail('E_SYNTAX', line, 'plain token with ": "') end
  return t
end

local function path_text(frame_path, key)
  local p = {}
  for i = 1, #frame_path do p[i] = frame_path[i] end
  p[#p + 1] = key
  local out = ''
  for _, k in ipairs(p) do
    out = type(k) == 'number' and (out .. '[' .. k .. ']') or (out == '' and k or out .. '.' .. k)
  end
  return out, p
end

-- One core export answers "is this a valid scalar token?". generate uses it on
-- every token a resolver writes, and typed.to_token uses it to decide plain vs
-- quoted. (The first run of this prototype had the byte rule only in parse, so
-- typed wrote a TAB inside a plain token.)
function core.is_token(t)
  if type(t) ~= 'string' or t == '' or t:find('[^\32-\126]') then return false end
  local ok, back = pcall(token, t, 0)
  return ok and back == t
end

-- parse(text, resolver?): no resolver = the untyped view (raw tokens).
function core.parse(text, resolver)
  local from = resolver and resolver.from_token or function(t) return t end
  assert(text:sub(-1) == '\n', 'E_NEWLINE')
  local root, pending, stack, line = nil, nil, {}, 0
  local function put(frame, key, v)
    if frame.kind == 'map' then frame.node[#frame.node + 1] = { key, v } else frame.node[#frame.node + 1] = v end
  end
  for raw in text:gmatch('([^\n]*)\n') do
    line = line + 1
    raw = raw:match('^(.-) *$')
    local indent, body = raw:match('^( *)(.*)$')
    if body ~= '' and body:sub(1, 1) ~= '#' then
      local d = #indent / 2
      local kind = (body == '-' or body:sub(1, 2) == '- ') and 'seq' or 'map'
      if not root then
        root = kind == 'map' and map() or seq()
        stack[0] = { kind = kind, node = root, path = {} }
      end
      if pending then
        local node = kind == 'map' and map() or seq()
        pending.value[pending.slot] = node -- fill the reserved slot
        local _, p = path_text(pending.frame.path, pending.key)
        stack[d] = { kind = kind, node = node, path = p }
        pending = nil
      end
      local frame = stack[d]
      if not frame or frame.kind ~= kind then fail('E_SYNTAX', line, 'structure') end
      for i = d + 1, #stack do stack[i] = nil end
      local key, rest
      if kind == 'seq' then key, rest = #frame.node + 1, body:sub(2):match('^ *(.*)$')
      else
        key, rest = body:match('^([^:]*):(.*)$')
        if not key then fail('E_SYNTAX', line, 'expected key: value') end
        rest = rest:match('^ *(.*)$')
        check_key(key, line)
      end
      if rest == '' or rest:sub(1, 1) == '#' then
        put(frame, key, false) -- placeholder, replaced by the child collection
        local n = #frame.node
        pending = frame.kind == 'map' and { frame = frame, key = key, value = frame.node[n], slot = 2 }
          or { frame = frame, key = key, value = frame.node, slot = n }
      elseif rest:match('^{}') or rest:match('^%[%]') then
        put(frame, key, rest:sub(1, 1) == '{' and map() or seq())
      else
        local t = token(rest, line)
        -- The resolver returns nil, code, message on rejection: nil is never a
        -- data value in Lua (null is typed.null), so the signal is unambiguous.
        local v, code, msg = from(t)
        if v == nil then fail(code, line, msg, (path_text(frame.path, key))) end
        put(frame, key, v)
      end
    end
  end
  return root
end

-- generate(value, resolver): resolver required; every written token is checked.
function core.generate(value, resolver)
  assert(resolver and resolver.to_token, 'generate needs a resolver')
  local out = {}
  local function walk(node, depth, path)
    local is_map = core.kind(node) == 'map'
    for i, item in ipairs(node) do
      local k, v = (is_map and item[1] or i), (is_map and item[2] or item)
      local prefix = ('  '):rep(depth) .. (is_map and (k .. ':') or '-')
      local p = path == '' and tostring(k) or path .. (is_map and ('.' .. k) or ('[' .. k .. ']'))
      if core.kind(v) then
        if #v == 0 then out[#out + 1] = prefix .. (core.kind(v) == 'map' and ' {}' or ' []')
        else out[#out + 1] = prefix; walk(v, depth + 1, p) end
      else
        local t, code, msg = resolver.to_token(v)
        if t == nil then fail(code, #out + 1, msg, p) end
        if not core.is_token(t) then fail('E_TOKEN', #out + 1, 'not a valid scalar token: ' .. t, p) end
        out[#out + 1] = prefix .. ' ' .. t
      end
    end
  end
  walk(value, 0, '')
  return table.concat(out, '\n') .. '\n'
end

-------------------------------------------------------------------- typed.lua (opt-in file)
local typed = {}
typed.null = setmetatable({}, { __tostring = function() return 'typed.null' end })
local MAX = '9007199254740991'
local NORWAY = { null = 1, ['true'] = 1, ['false'] = 1, yes = 1, no = 1, on = 1, off = 1, y = 1, n = 1 }
-- Range check on the digits, so Lua 5.1 doubles never round before the check.
local function safe_digits(d) return #d < #MAX or (#d == #MAX and d <= MAX) end

function typed.from_token(t)
  if t:sub(1, 1) == '"' then
    local bad
    local s = t:sub(2, -2):gsub('\\(.)', function(c)
      local r = ({ ['"'] = '"', ['\\'] = '\\', n = '\n', t = '\t' })[c]
      if not r then bad = bad or c end
      return r or ''
    end)
    if bad then return nil, 'E_ESCAPE', 'escape \\' .. bad .. ' is not allowed' end
    return s
  end
  if t == 'null' then return typed.null end
  if t == 'true' then return true end
  if t == 'false' then return false end
  if t == '-0' then return nil, 'E_RANGE', '-0 is read differently by some readers' end
  local digits = t:match('^%-?([1-9]%d*)$') or (t == '0' and '0')
  if digits then
    if not safe_digits(digits) then return nil, 'E_RANGE', t .. ' is beyond 2^53-1' end
    return math.tointeger and math.tointeger(tonumber(t)) or tonumber(t) -- 5.4: integer subtype
  end
  if t:match('^[%a_/]') and not NORWAY[t:lower()] then return t end
  return nil, 'E_SPELLING', 'plain ' .. t .. ' is read differently by YAML readers; quote it'
end

function typed.to_token(v)
  if v == typed.null then return 'null' end
  if type(v) == 'boolean' then return tostring(v) end
  if type(v) == 'number' then
    if v ~= math.floor(v) or math.abs(v) > 9007199254740991 then return nil, 'E_RANGE', 'not a safe integer' end
    return string.format('%d', v)
  end
  if type(v) ~= 'string' then return nil, 'E_VALUE', 'cannot write a ' .. type(v) end
  if v:find('[^\32-\126\n\t]') then return nil, 'E_STRING', 'only printable ASCII, LF and TAB' end
  if core.is_token(v) and typed.from_token(v) == v then return v end
  return '"' .. v:gsub('[\\"]', '\\%0'):gsub('\n', '\\n'):gsub('\t', '\\t') .. '"'
end

-------------------------------------------------------------------- my-versions.lua (user-written)
local versions = {
  from_token = function(t)
    if t:match('^%d+%.%d+[%.%d]*$') then return t end
    return typed.from_token(t)
  end,
  to_token = function(v)
    if type(v) == 'string' and v:match('^%d+%.%d+[%.%d]*$') then return v end
    return typed.to_token(v)
  end,
}

-------------------------------------------------------------------- demo
local function dump(v, ind)
  ind = ind or ''
  local kind = core.kind(v)
  if kind == 'map' then
    for _, kv in ipairs(v) do
      if core.kind(kv[2]) then print(ind .. kv[1] .. ':'); dump(kv[2], ind .. '  ')
      else print(ind .. kv[1] .. ': ' .. (type(kv[2]) == 'string' and ('%q'):format(kv[2]) or tostring(kv[2]))
        .. '  (' .. (math.type and math.type(kv[2]) or type(kv[2])) .. ')') end
    end
  elseif kind == 'seq' then
    for i, x in ipairs(v) do
      if core.kind(x) then print(ind .. '[' .. i .. ']'); dump(x, ind .. '  ')
      else print(ind .. '[' .. i .. '] ' .. (type(x) == 'string' and ('%q'):format(x) or tostring(x))) end
    end
  end
end
local function try(label, f)
  print('== ' .. label)
  local ok, e = pcall(f)
  if not ok then
    if type(e) == 'table' then print(('ERR %s line %s at %s: %s'):format(e.code, e.line, tostring(e.path), e.message))
    else print('ERR ' .. tostring(e)) end
  end
end

local doc = 'name: YAMX\nretries: 3\nbig: 9007199254740991\noptional: null\nnote: "a\\tb"\nitems:\n  - shell\n  - "123"\n'
print(_VERSION .. (jit and (' / ' .. jit.version) or ''))
try('untyped view: parse(doc)', function() dump(core.parse(doc)) end)
try('typed: parse(doc, typed)', function() dump(core.parse(doc, typed)) end)
try('round trip: generate(parse(doc, typed), typed)', function() io.write(core.generate(core.parse(doc, typed), typed)) end)
try('Norway: typed rejects NO on its line', function() core.parse('countries:\n  - GB\n  - NO\n', typed) end)
try('range checked on digits, not on a rounded double', function() core.parse('big: 9007199254740993\n', typed) end)
try('versions resolver (user-written, 8 lines)', function() dump(core.parse('version: 1.2\npython: 3.10\n', versions)) end)
try('typed writes "no" quoted', function() io.write(core.generate(map({ { 'answer', 'no' } }), typed)) end)
try('raw-style resolver cannot write "a: b"', function()
  core.generate(map({ { 'title', 'a: b' } }), { to_token = function(v) return v end })
end)
