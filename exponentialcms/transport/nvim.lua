-- Transport for Neovim (0.10 or later): curl through vim.system. Blocking by default; with request.callback set it
-- returns at once and calls callback(response, message) on the main loop when the answer is there.

-- luacheck: globals vim
local M = {}

-- The client passes request.callback to this transport instead of waiting.
M.async = true

local function parse_headers(text)
  -- curl -D writes every header block (100 Continue, ...): the last one is the answer's
  local status, headers = nil, {}
  for line in (text or ""):gmatch("[^\r\n]*") do
    local code = line:match("^HTTP/%S+%s+(%d%d%d)")
    if code then
      status, headers = tonumber(code), {}
    else
      local name, value = line:match("^([^:%s]+):%s*(.-)%s*$")
      if name then headers[name:lower()] = value end
    end
  end
  return status, headers
end

local function command(request, header_file, body_file)
  local cmd = { "curl", "--silent", "--show-error", "--max-time", tostring(request.timeout or 30),
    "--request", request.method or "GET", "--dump-header", header_file, "--output", body_file }
  for name, value in pairs(request.headers or {}) do
    cmd[#cmd + 1] = "--header"
    cmd[#cmd + 1] = name .. ": " .. value
  end
  if request.body then
    cmd[#cmd + 1] = "--data-binary"
    cmd[#cmd + 1] = request.body
  end
  cmd[#cmd + 1] = "--url"
  cmd[#cmd + 1] = request.url
  return cmd
end

local function read(path)
  local file = io.open(path, "rb")
  if not file then return "" end
  local text = file:read("*a")
  file:close()
  os.remove(path)
  return text
end

local function finish(result, header_file, body_file)
  local header_text, body = read(header_file), read(body_file)
  if result.code ~= 0 then
    return nil, "curl: " .. ((result.stderr or ""):gsub("%s+$", "")) .. " (exit " .. tostring(result.code) .. ")"
  end
  local status, headers = parse_headers(header_text)
  if not status then return nil, "curl: no HTTP answer" end
  return { status = status, headers = headers, body = body }
end

function M.request(request)
  if type(vim) ~= "table" or not vim.system then return nil, "vim.system is not there (Neovim 0.10 or later)" end
  local header_file, body_file = vim.fn.tempname(), vim.fn.tempname()
  local cmd = command(request, header_file, body_file)
  if request.callback then
    vim.system(cmd, { text = true }, vim.schedule_wrap(function(result)
      request.callback(finish(result, header_file, body_file))
    end))
    return nil, "async"
  end
  local result = vim.system(cmd, { text = true }):wait()
  return finish(result, header_file, body_file)
end

M._parse_headers = parse_headers

return M
