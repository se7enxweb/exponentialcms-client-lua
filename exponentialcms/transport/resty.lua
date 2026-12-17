-- Transport for OpenResty: lua-resty-http on nginx cosockets, so a request does not block the worker.
-- Usable wherever cosockets are (rewrite, access, content, timer phases; not in init or header/body filters).
--   opm get ledgetech/lua-resty-http   or   luarocks install lua-resty-http
--
-- Set lua_ssl_trusted_certificate in nginx.conf for https; ssl_verify is on.

local M = {}

-- request: { method, url, headers, body, timeout (seconds), ssl_verify } -> { status, headers, body } or nil, message
function M.request(request)
  local ok, http = pcall(require, "resty.http")
  if not ok then return nil, "lua-resty-http is not installed (opm get ledgetech/lua-resty-http)" end
  local httpc, message = http.new()
  if not httpc then return nil, message end
  httpc:set_timeout(math.floor((request.timeout or 30) * 1000))
  local res, err = httpc:request_uri(request.url, {
    method = request.method or "GET",
    headers = request.headers,
    body = request.body,
    ssl_verify = request.ssl_verify ~= false,
  })
  if not res then return nil, err end
  local headers = {}
  for name, value in pairs(res.headers or {}) do
    if type(value) == "table" then value = table.concat(value, ", ") end
    headers[string.lower(name)] = value
  end
  return { status = res.status, headers = headers, body = res.body or "" }
end

-- Is this OpenResty with cosockets and lua-resty-http?
function M.available()
  -- luacheck: globals ngx
  return type(ngx) == "table" and type(ngx.socket) == "table" and pcall(require, "resty.http")
end

return M
