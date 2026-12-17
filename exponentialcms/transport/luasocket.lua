-- Transport for plain Lua: LuaSocket for http, LuaSec (ssl.https) for https. Blocking.
--   luarocks install luasocket luasec

local M = {}

local function lower_headers(headers)
  local out = {}
  for name, value in pairs(headers or {}) do
    out[string.lower(name)] = value
  end
  return out
end

-- request: { method, url, headers, body, timeout (seconds) } -> { status, headers, body } or nil, message
function M.request(request)
  local ok, http = pcall(require, "socket.http")
  if not ok then return nil, "luasocket is not installed (luarocks install luasocket)" end
  local ltn12 = require("ltn12")
  local requester = http
  if request.url:match("^https:") then
    local ok_ssl, https = pcall(require, "ssl.https")
    if not ok_ssl then return nil, "luasec is not installed, it is needed for https (luarocks install luasec)" end
    requester = https
  end
  local chunks = {}
  local headers_out, source = request.headers, nil
  if request.body then
    headers_out = {}
    for name, value in pairs(request.headers or {}) do
      headers_out[name] = value
    end
    headers_out["Content-Length"] = tostring(#request.body)
    source = ltn12.source.string(request.body)
  end
  local saved = requester.TIMEOUT
  requester.TIMEOUT = request.timeout
  local result, status, headers = requester.request({
    url = request.url,
    method = request.method or "GET",
    headers = headers_out,
    source = source,
    sink = ltn12.sink.table(chunks),
    redirect = false,
  })
  requester.TIMEOUT = saved
  if not result or type(status) ~= "number" then
    return nil, tostring(status)
  end
  return { status = status, headers = lower_headers(headers), body = table.concat(chunks) }
end

return M
