-- The Lua client of the Exponential content REST API (/api/content/v1), generated from the kernel's core contract.
--
--   local exponentialcms = require("exponentialcms")
--   local client = exponentialcms.new({ base_url = "https://www.example.com/api/content/v1", language = "eng-GB" })
--   local content, err, meta = client:get_content(57)
--
-- Every operation of the contract (exponentialcms/generated.lua) is a method of the client. Its required
-- parameters are positional, in contract order, then the request body when the operation requires one (a table,
-- sent as JSON); the optional ones go in a table after them, by their snake_case name (limit, cursor, sort, lang,
-- image_aliases, if_none_match ..., and body for an optional request body). A list parameter is a table of
-- values, sent comma separated. A call answers value, err, meta: the decoded
-- JSON on success (err nil), or nil and an exponentialcms.Error; meta (exponentialcms.Meta) has the headers of the
-- answer in both cases. With opts.callback the answer goes to callback(value, err, meta) instead (asynchronous with
-- the Neovim transport).

local generated = require("exponentialcms.generated")
local json = require("exponentialcms.json")
local url = require("exponentialcms.url")
local Error = require("exponentialcms.error")
local Meta = require("exponentialcms.meta")

local M = {}

M.VERSION = "0.0.2"
M.USER_AGENT = "exponentialcms-client-lua/" .. M.VERSION
M.SCHEMA_HASH = generated.SCHEMA_HASH
M.schemas = generated.schemas
M.operations = generated.operations
M.Error = Error
M.Meta = Meta
M.json = json
M.null = json.null
M.DEFAULT_TIMEOUT = 30

local TRANSPORTS = {
  resty = "exponentialcms.transport.resty",
  luasocket = "exponentialcms.transport.luasocket",
  nvim = "exponentialcms.transport.nvim",
}

-- The transport for this runtime: lua-resty-http inside OpenResty, curl through vim.system inside Neovim, LuaSocket
-- (and LuaSec for https) otherwise.
function M.default_transport()
  -- luacheck: globals ngx vim
  if type(ngx) == "table" and type(ngx.socket) == "table" and pcall(require, "resty.http") then
    return "resty"
  end
  if type(vim) == "table" and type(vim.system) == "function" then
    return "nvim"
  end
  return "luasocket"
end

local function resolve_transport(transport)
  transport = transport or M.default_transport()
  if type(transport) == "string" then
    local name = TRANSPORTS[transport]
    if not name then error("exponentialcms: unknown transport " .. transport, 3) end
    return require(name)
  end
  if type(transport) == "function" then
    return { request = transport }
  end
  if type(transport) == "table" and type(transport.request) == "function" then
    return transport
  end
  error("exponentialcms: transport is a name, a function or a table with request()", 3)
end

local Client = {}
Client.__index = Client
M.Client = Client

-- Makes a client. options:
--   base_url       the API, e.g. https://www.example.com/api/content/v1 (required)
--   language       the translation every request reads unless it sets lang (eng-GB)
--   image_aliases  the image aliases every request lists unless it sets image_aliases (a string "a,b" or a list)
--   token          a personal API key (expk_...) or an OAuth2 access token; without it requests run as anonymous
--   user_agent     the User-Agent (default exponentialcms-client-lua/<version>)
--   timeout        seconds (default 30)
--   transport      "resty", "luasocket", "nvim", a function(request) or a table with request(request)
--   keep_null      true keeps JSON null as exponentialcms.null in objects (default: the key is left out)
--   ssl_verify     false switches certificate checks off (resty transport only; for tests)
function M.new(options)
  if type(options) == "string" then options = { base_url = options } end
  if type(options) ~= "table" or type(options.base_url) ~= "string" then
    error("exponentialcms.new: base_url is required", 2)
  end
  local base = options.base_url:gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
  if not base:match("^https?://[^/]+") then
    error("exponentialcms.new: base_url is not an http or https address: " .. options.base_url, 2)
  end
  local aliases = options.image_aliases
  if type(aliases) == "table" then aliases = table.concat(aliases, ",") end
  return setmetatable({
    base_url = base,
    language = options.language,
    image_aliases = aliases,
    token = options.token,
    user_agent = options.user_agent or M.USER_AGENT,
    timeout = options.timeout or M.DEFAULT_TIMEOUT,
    keep_null = options.keep_null == true,
    ssl_verify = options.ssl_verify,
    transport = resolve_transport(options.transport),
  }, Client)
end

local operations_by_name = {}
for _, op in ipairs(generated.operations) do
  operations_by_name[op.method] = op
  operations_by_name[op.id] = op
end

local function invalid(op, message)
  return Error.new({ kind = "invalid", operation = op.id, message = op.method .. ": " .. message })
end

local function is_integer(value)
  return type(value) == "number" and value == math.floor(value) and value > -math.huge and value < math.huge
end

local function enum_values(name)
  local schema = generated.schemas[name]
  return schema and schema.values or {}
end

-- The text a parameter is sent as, or nil and a message.
local function param_text(param, value)
  local kind = param.type.kind
  if kind == "list" then
    -- style form, explode false: the values comma separated, each percent-encoded (the answer is encoded already;
    -- a string is taken as the values written comma separated)
    if type(value) == "string" then return (url.encode(value):gsub("%%2C", ",")) end
    if type(value) ~= "table" then return nil, param.name .. " must be a list" end
    local item = { name = param.name, type = param.type.of, minimum = param.minimum, maximum = param.maximum }
    local texts = {}
    for index, entry in ipairs(value) do
      local text, message = param_text(item, entry)
      if not text then return nil, message .. " (item " .. index .. ")" end
      texts[#texts + 1] = url.encode(text)
    end
    return table.concat(texts, ",")
  end
  if kind == "integer" then
    if not is_integer(value) then return nil, param.name .. " must be an integer" end
    if param.minimum and value < param.minimum then return nil, param.name .. " must be at least " .. param.minimum end
    if param.maximum and value > param.maximum then return nil, param.name .. " must be at most " .. param.maximum end
    return string.format("%d", value)
  elseif kind == "number" then
    if type(value) ~= "number" then return nil, param.name .. " must be a number" end
    return tostring(value)
  elseif kind == "boolean" then
    if type(value) ~= "boolean" then return nil, param.name .. " must be a boolean" end
    return value and "true" or "false"
  elseif kind == "enum" then
    for _, allowed in ipairs(enum_values(param.type.name)) do
      if value == allowed then return value end
    end
    return nil, param.name .. " must be one of " .. table.concat(enum_values(param.type.name), ", ")
  else
    if type(value) == "number" then return tostring(value) end
    if type(value) ~= "string" then return nil, param.name .. " must be a string" end
    return value
  end
end

-- The request an operation makes from its arguments (by name), or nil and an Error.
function Client:build_request(op, args)
  local values = {}
  local known = { callback = true, body = op.body ~= nil }
  for _, param in ipairs(op.params) do
    known[param.name], known[param.wire] = true, true
    local value = args[param.name]
    if value == nil then value = args[param.wire] end
    if value == nil and param.name == "lang" then value = self.language end
    if value == nil and param.name == "image_aliases" then value = self.image_aliases end
    if type(value) == "table" and param.name == "image_aliases" then value = table.concat(value, ",") end
    if value == nil then
      if param.required then return nil, invalid(op, param.name .. " is required") end
    else
      local text, message = param_text(param, value)
      if not text then return nil, invalid(op, message) end
      values[param.name] = text
    end
  end
  for key in pairs(args) do
    if not known[key] then return nil, invalid(op, "no parameter " .. tostring(key)) end
  end
  local path = {}
  for _, segment in ipairs(op.segments) do
    if type(segment) == "table" then
      path[#path + 1] = url.encode(values[segment.param])
    else
      path[#path + 1] = segment
    end
  end
  local query = {}
  local headers = {
    ["Accept"] = "application/json, application/problem+json",
    ["User-Agent"] = self.user_agent,
  }
  if self.token and self.token ~= "" then
    headers["Authorization"] = "Bearer " .. self.token
  end
  for _, param in ipairs(op.params) do
    local value = values[param.name]
    if value ~= nil then
      if param.location == "query" then
        query[#query + 1] = { param.wire, value, encoded = param.type.kind == "list" }
      elseif param.location == "header" then
        headers[param.wire] = value
      end
    end
  end
  local address = self.base_url .. "/" .. table.concat(path, "/")
  if #query > 0 then address = address .. "?" .. url.query(query) end
  local body
  if op.body then
    if args.body == nil then
      if op.body.required then return nil, invalid(op, "body is required") end
    else
      if type(args.body) ~= "table" then return nil, invalid(op, "body must be a table") end
      local text, message = json.encode(args.body)
      if not text then return nil, invalid(op, "body: " .. message) end
      body = text
      headers["Content-Type"] = "application/json"
    end
  end
  return {
    method = op.http_method or "GET",
    url = address,
    headers = headers,
    body = body,
    timeout = self.timeout,
    ssl_verify = self.ssl_verify,
  }
end

-- Reads an answer: value, err, meta.
function Client:read_response(op, response, message)
  if not response then
    return nil, Error.new({ kind = "transport", operation = op.id, message = op.id .. ": " .. tostring(message) })
  end
  local status = tonumber(response.status) or 0
  local meta = Meta.new(status, response.headers)
  local body = response.body or ""
  if status == 304 then
    return nil, Error.new({ kind = "not_modified", operation = op.id, status = 304, meta = meta }), meta
  end
  if status >= 200 and status < 300 then
    local value, decode_message = json.decode(body)
    if value == nil then
      return nil, Error.new({ kind = "decode", operation = op.id, status = status, meta = meta, body = body,
        message = op.id .. ": the answer is not JSON: " .. tostring(decode_message) }), meta
    end
    if not self.keep_null then json.strip_null(value) end
    return value, nil, meta
  end
  local problem = json.decode(body)
  if type(problem) == "table" then json.strip_null(problem) end
  if type(problem) == "table" and problem.code ~= nil and problem.title ~= nil then
    return nil, Error.new({
      kind = "api", operation = op.id, status = status, meta = meta, problem = problem,
      code = problem.code, title = problem.title, detail = problem.detail, request_id = problem.requestId,
      retry_after = meta.retry_after,
    }), meta
  end
  return nil, Error.new({ kind = "status", operation = op.id, status = status, meta = meta, body = body,
    retry_after = meta.retry_after }), meta
end

-- Runs an operation by its method name or operationId, with every argument by name:
--   client:call("list_children", { location_id = 2, limit = 10 })
function Client:call(name, args)
  local op = operations_by_name[name]
  if not op then
    local err = Error.new({ kind = "invalid", message = "no operation " .. tostring(name) })
    return nil, err
  end
  args = args or {}
  local callback = args.callback
  local request, err = self:build_request(op, args)
  if not request then
    if callback then callback(nil, err) return end
    return nil, err
  end
  if callback then
    if self.transport.async then
      request.callback = function(response, message)
        callback(self:read_response(op, response, message))
      end
      self.transport.request(request)
      return
    end
    callback(self:read_response(op, self.transport.request(request)))
    return
  end
  return self:read_response(op, self.transport.request(request))
end

for _, op in ipairs(generated.operations) do
  local required = {}
  for _, param in ipairs(op.params) do
    if param.required then required[#required + 1] = param.name end
  end
  if op.body and op.body.required then required[#required + 1] = "body" end
  local count = #required
  Client[op.method] = function(self, ...)
    local positional = { ... }
    local args = {}
    local opts = positional[count + 1]
    if opts ~= nil and type(opts) ~= "table" then
      return nil, invalid(op, "the options after " .. count .. " argument(s) must be a table")
    end
    for key, value in pairs(opts or {}) do
      args[key] = value
    end
    for index, name in ipairs(required) do
      if positional[index] ~= nil then args[name] = positional[index] end
    end
    return self:call(op.method, args)
  end
end

-- The content at a URL alias ("/about-us"; "/" is the root of the siteaccess), with the options of resolve_path.
-- The alias is sent as urlAlias and as path: a current kernel takes urlAlias when both are there, and an older one,
-- which asks for path, still answers.
function Client:resolve(alias, opts)
  local args = {}
  for key, value in pairs(opts or {}) do
    args[key] = value
  end
  args.url_alias, args.path = alias, alias
  return self:call("resolve_path", args)
end

-- A field of a content (content.fields[name]), nil when it is not there or null.
function M.field(content, name)
  local fields = type(content) == "table" and content.fields
  if type(fields) ~= "table" then return nil end
  local value = fields[name]
  if value == json.null then return nil end
  return value
end

local function check(type_, value, where, path)
  local kind = type_.kind
  if kind == "null" then
    if value == nil or value == json.null then return true end
    return check(type_.of, value, where, path)
  end
  if value == nil or value == json.null then return nil, path .. " is null" end
  if kind == "integer" then
    if not is_integer(value) then return nil, path .. " is not an integer" end
  elseif kind == "number" then
    if type(value) ~= "number" then return nil, path .. " is not a number" end
  elseif kind == "boolean" then
    if type(value) ~= "boolean" then return nil, path .. " is not a boolean" end
  elseif kind == "string" or kind == "datetime" or kind == "enum" then
    -- an enum of an answer is open: a newer installation may send a value this client does not know
    if type(value) ~= "string" then return nil, path .. " is not a string" end
  elseif kind == "any" then
    return true
  elseif kind == "map" then
    if type(value) ~= "table" then return nil, path .. " is not an object" end
  elseif kind == "list" then
    if type(value) ~= "table" then return nil, path .. " is not a list" end
    for index, item in ipairs(value) do
      local ok, message = check(type_.of, item, where, path .. "[" .. index .. "]")
      if not ok then return nil, message end
    end
  elseif kind == "ref" then
    local schema = generated.schemas[type_.name]
    if not schema then return nil, "no schema " .. type_.name end
    if schema.kind == "alias" then return check(schema.type, value, type_.name, path) end
    if schema.kind == "enum" then return check({ kind = "enum" }, value, type_.name, path) end
    if type(value) ~= "table" then return nil, path .. " is not an object (" .. type_.name .. ")" end
    for _, field in ipairs(schema.fields) do
      local item = value[field.name]
      if item == nil and field.required and field.type.kind ~= "null" then
        return nil, path .. "." .. field.name .. " is missing (" .. type_.name .. ")"
      end
      if item ~= nil then
        local ok, message = check(field.type, item, type_.name, path .. "." .. field.name)
        if not ok then return nil, message end
      end
    end
  end
  return true
end

-- Does a decoded value follow a schema of the contract? true, or nil and where it does not. Properties the schema
-- does not name are allowed (a newer installation may send more).
function M.check(schema_name, value)
  if not generated.schemas[schema_name] then return nil, "no schema " .. tostring(schema_name) end
  return check({ kind = "ref", name = schema_name }, value, schema_name, schema_name)
end

return M
