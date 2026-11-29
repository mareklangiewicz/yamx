-- YAMX CLI (#21) over the core and add-ons beside this file, for Lua 5.1,
-- LuaJIT and newer:
--   lua yamx-cli.lua [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-
-- The same flags and records as yamx-cli.sh and yamx-cli.mjs. Records are
-- `depth SEP kind SEP key SEP value RS`, in preorder, with the value last;
-- RS is LF by default.
-- - parse without a resolver prints raw `scalar` records; typed and a user
--   resolver print str, int, bool and null records.
-- - validate with a resolver also resolves every scalar.
-- - generate reads records; json reads a document. Both require --resolver.
-- A PATH (any value containing /) is a Lua file returning a table with
-- from_scalar and to_scalar; its values must be what typed records hold.
-- Exit status: 0 success, 1 invalid data, 2 usage, I/O or resolver failure.
-- The files load each other with require only, so they share one typed.null.
local directory = arg[0]:match('^(.*/)') or './'
package.path = directory .. '?.lua;' .. package.path
local yamx = require('yamx')
local typed = require('yamx-typed')
local json = require('yamx-json')

local function usage(message)
  io.stderr:write('usage: lua yamx-cli.lua [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-\n')
  if message then io.stderr:write(message, '\n') end
  os.exit(2)
end
local function io_error(message)
  io.stderr:write('E_IO: ', message, '\n')
  os.exit(2)
end

local options, i = { ['--profile'] = 'B', ['--sep'] = '|', ['--rs'] = '\n' }, 1
local known = { ['--profile'] = true, ['--resolver'] = true, ['--sep'] = true, ['--rs'] = true }
while #arg - i + 1 > 2 and known[arg[i]] do options[arg[i]], i = arg[i + 1], i + 2 end
local operation, file = arg[i], arg[i + 1]
local profile, resolver_name, sep, rs = options['--profile'], options['--resolver'], options['--sep'], options['--rs']
if not file or arg[i + 2] or not ({ validate = true, parse = true, generate = true, json = true })[operation] then usage() end
if profile ~= 'M' and profile ~= 'B' then usage('unknown profile: ' .. profile) end
-- TAB, or one printable character that can never occur in a depth, kind or
-- plain key; a quoted key holding it is E_RECORD (#22).
if sep ~= '\t' and (not sep:find('^[!-~]$') or sep:find('[A-Za-z0-9_$./%-]')) then usage('unsupported separator') end
-- LF, or a C0 control byte that no value can hold: not NUL, TAB or CR (#22).
if #rs ~= 1 or rs:byte() > 31 or rs == '\0' or rs == '\t' or rs == '\r' then usage('unsupported record terminator') end
if (operation == 'generate' or operation == 'json') and not resolver_name then usage(operation .. ' requires --resolver') end
if resolver_name and resolver_name ~= 'raw' and resolver_name ~= 'typed' and not resolver_name:find('/', 1, true) then
  usage('unknown resolver: ' .. resolver_name)
end

local function read_file(path)
  local handle = io.open(path, 'rb')
  if not handle then return nil end
  local text = handle:read('*a')
  local closed = handle:close()
  return closed and text or nil
end
-- Standard Lua has no stat API; POSIX sh/test checks for a regular file.
-- Quote every byte of the path: input and path content are never shell code.
local function regular(path)
  local status = os.execute('test -f ' .. "'" .. path:gsub("'", "'\\''") .. "'")
  return status == true or status == 0
end

-- What a typed record can hold; a user resolver's values are checked against it.
local function check_value(value, code, message)
  if value == nil then return nil, code, message end
  local kind = type(value)
  if kind == 'string' then
    if yamx.unsupported_byte(value, 'string') then
      return nil, 'E_STRING', 'record strings hold LF, TAB, CR and the characters the core accepts'
    end
  elseif kind == 'number' then
    if value ~= value or value % 1 ~= 0 or value > 2 ^ 53 - 1 or value < -(2 ^ 53 - 1) then
      return nil, 'E_RANGE', 'record integers are within +-(2^53-1)'
    end
  elseif kind ~= 'boolean' and value ~= typed.null then
    return nil, 'E_VALUE', 'records hold strings, integers, booleans and typed.null'
  end
  return value
end
local resolver = yamx.raw
if resolver_name == 'typed' then resolver = typed
elseif resolver_name and resolver_name ~= 'raw' then
  local ok, module = pcall(dofile, resolver_name)
  if not ok or type(module) ~= 'table' then io_error('expected a loadable resolver file') end
  if type(module.from_scalar) ~= 'function' or type(module.to_scalar) ~= 'function' then
    io_error('a resolver file returns from_scalar and to_scalar')
  end
  resolver = { from_scalar = function(scalar) return check_value(module.from_scalar(scalar)) end,
    to_scalar = module.to_scalar }
end
local is_raw = resolver == yamx.raw
-- Raw parse needs no hook: the untyped view is the raw values.
local from_scalar = not is_raw and resolver.from_scalar or nil
-- Records ending with LF cannot hold a value with LF, so parse refuses one;
-- the hook rejection gets the input line and the path (#22).
if from_scalar and operation == 'parse' and rs == '\n' then
  local read = from_scalar
  from_scalar = function(scalar)
    local value, code, message = read(scalar)
    if type(value) == 'string' and value:find('\n', 1, true) then
      return nil, 'E_RECORD', 'a value holds LF; choose another --rs'
    end
    return value, code, message
  end
end

local function fail(code, line, message)
  error(setmetatable({ code = code, line = line, message = message },
    { __tostring = function(e) return e.code .. ' line ' .. e.line .. ': ' .. e.message end }), 0)
end

-- Leaf records as values. Raw reads only scalar records; every other resolver
-- reads the typed kinds. Any other kind is rejected, as the shell resolvers do.
local function leaf(kind, text, line)
  if is_raw then
    if kind ~= 'scalar' then fail('E_VALUE', line, 'the raw resolver writes only scalar records') end
    return text
  end
  if kind == 'str' then return text end
  if kind == 'int' then
    if not (text == '0' or text == '-0' or text:find('^%-?[1-9][0-9]*$')) then fail('E_VALUE', line, 'expected a decimal integer') end
    if not typed.is_safe_integer_text(text) then fail('E_RANGE', line, 'integers are limited to +-(2^53-1)') end
    if text == '-0' then return 0 end -- the value 0, as in every writer
    return tonumber(text)
  end
  if kind == 'bool' then
    if text ~= 'true' and text ~= 'false' then fail('E_VALUE', line, 'expected true or false') end
    return text == 'true'
  end
  if kind == 'null' then
    if text ~= '' then fail('E_VALUE', line, 'a null record has an empty value') end
    return typed.null
  end
  fail('E_VALUE', line, 'typed records are str, int, bool or null')
end

-- Records to a tree, with the shell library's record checks and codes. The
-- core's generate then numbers nodes in preorder, which equals record lines.
local function read_records(text)
  if text == '' then fail('E_EMPTY', 1, 'expected a collection') end
  -- Records carry the record characters (#22); the terminator counts as the
  -- LF it replaces, and under another terminator LF is value text. Each C0
  -- byte stands for itself in a pattern.
  local checked = rs == '\n' and text or (text:gsub(rs, '\n'))
  local bad = yamx.unsupported_byte(checked, 'record', profile)
  if bad then
    local _, count = text:sub(1, bad - 1):gsub(rs, '')
    fail('E_CHARACTER', count + 1, 'unsupported byte')
  end
  if text:sub(-1) ~= rs then
    local _, count = text:gsub(rs, '')
    fail('E_NEWLINE', count + 1, 'expected a final record terminator')
  end
  local stack, seen, top, line, start = {}, {}, -1, 0, 1
  while start <= #text do
    local finish = text:find(rs, start, true)
    local rest = text:sub(start, finish - 1)
    start = finish + 1
    line = line + 1
    local fields = {}
    for f = 1, 3 do
      local at = rest:find(sep, 1, true)
      if not at then fail('E_SYNTAX', line, 'expected depth SEP kind SEP key SEP value') end
      fields[f], rest = rest:sub(1, at - 1), rest:sub(at + 1)
    end
    local depth_text, kind, key = fields[1], fields[2], fields[3]
    if not (depth_text == '0' or depth_text:find('^[1-9][0-9]*$')) then fail('E_SYNTAX', line, 'expected a decimal depth') end
    if #depth_text > 2 or tonumber(depth_text) > 32 then fail('E_DEPTH', line, 'maximum depth is 32') end
    local depth = tonumber(depth_text)
    if kind == '' then fail('E_SYNTAX', line, 'expected a record kind') end
    local container = kind == 'map' or kind == 'seq'
    local parent = depth > 0 and depth - 1 <= top and stack[depth - 1] or nil
    if line == 1 then
      if depth ~= 0 or not container or key ~= '' then fail('E_SYNTAX', line, 'expected one root collection') end
      if profile == 'M' and kind ~= 'map' then fail('E_SYNTAX', line, 'the YAM(M) root is a map') end
    else
      if not parent then fail('E_SYNTAX', line, 'missing parent collection') end
      if yamx.kind(parent) == 'map' then
        if not yamx.is_key(key, profile) then fail('E_KEY', line, 'unsupported key') end
        if seen[parent][key] then fail('E_DUPLICATE', line, 'duplicate mapping key') end
        seen[parent][key] = true
      elseif key ~= '' then fail('E_KEY', line, 'sequence items have no key') end
      if profile == 'M' and container then fail('E_SYNTAX', line, 'YAM(M) values are scalars') end
    end
    if container and rest ~= '' then fail('E_SYNTAX', line, 'expected an empty value') end
    local node
    if kind == 'map' then node = yamx.map(); seen[node] = {}
    elseif kind == 'seq' then node = yamx.seq()
    else node = leaf(kind, rest, line) end
    if parent then parent[#parent + 1] = yamx.kind(parent) == 'map' and { key, node } or node end
    -- Only collections can be parents; a leaf closes deeper levels.
    for d = depth, top do stack[d] = nil end
    top = container and depth or depth - 1
    if container then stack[depth] = node end
  end
  return stack[0]
end

-- The input line of the nth node after the root: each comes from one
-- content line, in order (blank and comment lines hold no node).
local function node_line(text, n)
  local line = 0
  for raw in (text .. '\n'):gmatch('([^\n]*)\n') do
    line = line + 1
    local first = raw:match('^ *(.)')
    if first and first ~= '#' then
      n = n - 1
      if n == 0 then return line end
    end
  end
  return line
end
-- Parse results as records; values are what typed records hold. Only a
-- quoted key can hold the separator, which would split the record (#22).
local function write_records(root, source)
  local out = {}
  local count = 0
  local function visit(node, depth, key)
    if depth > 0 and key:find(sep, 1, true) then
      fail('E_RECORD', node_line(source, count), 'a key holds the --sep byte; choose another --sep')
    end
    count = count + 1
    local kind = yamx.kind(node)
    local text = ''
    if not kind then
      if is_raw then kind = 'scalar'; text = node
      elseif node == typed.null then kind = 'null'
      elseif type(node) == 'number' then kind = 'int'; text = string.format('%d', node)
      elseif type(node) == 'boolean' then kind = 'bool'; text = tostring(node)
      else kind = 'str'; text = node end
    end
    out[#out + 1] = depth .. sep .. kind .. sep .. key .. sep .. text .. rs
    if kind == 'map' then for _, pair in ipairs(node) do visit(pair[2], depth + 1, pair[1]) end
    elseif kind == 'seq' then for _, item in ipairs(node) do visit(item, depth + 1, '') end end
  end
  visit(root, 0, '')
  return table.concat(out)
end

local text
if file == '-' then text = io.read('*a')
elseif regular(file) then text = read_file(file) end
if not text then io_error(file == '-' and 'cannot read standard input' or 'expected a readable regular file or -') end
local ok, result = pcall(function()
  if operation == 'validate' then yamx.validate(text, from_scalar, profile); return '' end
  if operation == 'parse' then return write_records(yamx.parse(text, from_scalar, profile), text) end
  if operation == 'json' then return json.to_json(yamx.parse(text, from_scalar, profile)) end
  return yamx.generate(read_records(text), resolver.to_scalar, profile)
end)
if not ok then
  -- Anything but a document error is a failure, such as a crashing resolver.
  if type(result) ~= 'table' or not result.code then io_error(tostring(result)) end
  io.stderr:write(tostring(result), '\n')
  os.exit(1)
end
-- Buffer all validated data; flush explicitly so a failed write is an I/O
-- error rather than one discovered only at interpreter shutdown.
if not io.stdout:write(result) or not io.stdout:flush() then io_error('cannot write output') end
