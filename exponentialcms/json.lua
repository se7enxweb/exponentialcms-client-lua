-- The JSON decoder of the client: lua-cjson when it is there (OpenResty and Neovim ship it; in Neovim as
-- vim.json), dkjson (pure Lua) otherwise. json.use("cjson" | "vim" | "dkjson") picks one by hand.
--
-- JSON null comes back as json.null (a sentinel every backend shares through this module) so that arrays keep
-- their positions; the client turns it into nil in objects unless it was built with keep_null = true.

local M = {}

M.null = setmetatable({}, {
  __tostring = function() return "null" end,
  __name = "exponentialcms.null",
})

local backend_name, backend_decode, backend_null

local function normalize(value, raw_null)
  if value == raw_null and raw_null ~= nil then
    return M.null
  end
  if type(value) == "table" then
    for k, v in pairs(value) do
      if v == raw_null or type(v) == "table" then
        value[k] = normalize(v, raw_null)
      end
    end
    setmetatable(value, nil)
  end
  return value
end

local loaders = {
  cjson = function()
    local ok, cjson = pcall(require, "cjson.safe")
    if not ok then
      ok, cjson = pcall(require, "cjson")
    end
    if not ok or type(cjson) ~= "table" or not cjson.decode then return nil end
    -- the safe variant answers nil, message; the plain one raises
    local decode = cjson.decode
    return function(text)
      local ok2, value, message = pcall(decode, text)
      if not ok2 then return nil, tostring(value) end
      if value == nil then return nil, message or "not JSON" end
      return value
    end, cjson.null
  end,
  vim = function()
    -- luacheck: globals vim
    if type(vim) ~= "table" or type(vim.json) ~= "table" or not vim.json.decode then return nil end
    return function(text)
      local ok, value = pcall(vim.json.decode, text)
      if not ok then return nil, tostring(value) end
      return value
    end, vim.NIL
  end,
  dkjson = function()
    local ok, dkjson = pcall(require, "dkjson")
    if not ok or type(dkjson) ~= "table" then return nil end
    local sentinel = {}
    return function(text)
      local value, _, message = dkjson.decode(text, 1, sentinel)
      if message then return nil, message end
      return value
    end, sentinel
  end,
}

-- Picks a backend by name; an error when it is not installed.
function M.use(name)
  local loader = loaders[name]
  if not loader then error("exponentialcms.json: no backend " .. tostring(name), 2) end
  local decode, null = loader()
  if not decode then error("exponentialcms.json: " .. name .. " is not installed", 2) end
  backend_name, backend_decode, backend_null = name, decode, null
  return name
end

local function pick()
  for _, name in ipairs({ "cjson", "vim", "dkjson" }) do
    local decode, null = loaders[name]()
    if decode then
      backend_name, backend_decode, backend_null = name, decode, null
      return
    end
  end
  error("exponentialcms: no JSON library: install lua-cjson or dkjson (luarocks install dkjson)", 3)
end

-- The name of the backend in use ("cjson", "vim" or "dkjson").
function M.backend()
  if not backend_decode then pick() end
  return backend_name
end

-- Decodes JSON text: the value, or nil and a message.
function M.decode(text)
  if not backend_decode then pick() end
  local value, message = backend_decode(text)
  if value == nil then return nil, message end
  return normalize(value, backend_null)
end

-- Is a value JSON null?
function M.is_null(value)
  return value == M.null
end

-- Removes json.null from objects (their keys go away) and keeps it in arrays, where it holds a position.
function M.strip_null(value)
  if type(value) ~= "table" then return value end
  local n = #value
  for k, v in pairs(value) do
    local in_array = type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)
    if v == M.null then
      if not in_array then value[k] = nil end
    elseif type(v) == "table" then
      M.strip_null(v)
    end
  end
  return value
end

-- The JSON encoder of request bodies, in plain Lua (the same text with every backend). A table is an array when its
-- keys are 1..n (n > 0), an object otherwise (an empty table is {}); json.array(t) marks a table as an array, so
-- that an empty one is []. json.null is null. Answers the text, or nil and a message.
local ARRAY = setmetatable({}, { __mode = "k" })

function M.array(value)
  ARRAY[value] = true
  return value
end

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r",
  ["\t"] = "\\t" }

local function encode_string(text)
  return '"' .. text:gsub('[%c"\\]', function(ch)
    return ESCAPES[ch] or string.format("\\u%04x", string.byte(ch))
  end) .. '"'
end

local function is_array(value)
  if ARRAY[value] then return true end
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then return false end
    count = count + 1
  end
  return count > 0 and count == #value
end

local function encode_value(value, seen)
  local kind = type(value)
  if value == M.null then return "null" end
  if kind == "string" then return encode_string(value) end
  if kind == "boolean" then return value and "true" or "false" end
  if kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then
      return nil, "a number that JSON cannot write: " .. tostring(value)
    end
    if value == math.floor(value) and value > -2 ^ 53 and value < 2 ^ 53 then
      return string.format("%d", value)
    end
    return string.format("%.17g", value)
  end
  if kind ~= "table" then return nil, "a " .. kind .. " is not JSON" end
  if seen[value] then return nil, "a table that contains itself" end
  seen[value] = true
  local parts = {}
  if is_array(value) then
    for index = 1, #value do
      local text, message = encode_value(value[index], seen)
      if not text then return nil, message end
      parts[#parts + 1] = text
    end
    seen[value] = nil
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for key in pairs(value) do
    if type(key) ~= "string" then return nil, "an object key that is not a string: " .. tostring(key) end
    keys[#keys + 1] = key
  end
  table.sort(keys)
  for _, key in ipairs(keys) do
    local text, message = encode_value(value[key], seen)
    if not text then return nil, message end
    parts[#parts + 1] = encode_string(key) .. ":" .. text
  end
  seen[value] = nil
  return "{" .. table.concat(parts, ",") .. "}"
end

function M.encode(value)
  return encode_value(value, {})
end

return M
