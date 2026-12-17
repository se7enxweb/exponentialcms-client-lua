-- The client against spec/integration/mock_server.py through a real transport: plain Lua (LuaSocket) or Neovim
-- (nvim -l spec/integration/run.lua). Exits 1 on the first failure.
--   lua spec/integration/run.lua [base_url]
package.path = "./?.lua;./?/init.lua;" .. package.path

local exponentialcms = require("exponentialcms")
local base = (arg and arg[1]) or os.getenv("EXPONENTIAL_BASE_URL") or "http://127.0.0.1:8090/api/content/v1"
local failures = 0

local function check(condition, message)
  if condition then
    print("PASS " .. message)
  else
    print("FAIL " .. message)
    failures = failures + 1
  end
end

local client = exponentialcms.new({ base_url = base, language = "eng-GB", token = "expk_test" })
print("transport " .. exponentialcms.default_transport() .. ", json " .. exponentialcms.json.backend())

local content, err, meta = client:get_content(57)
check(err == nil and content and content.name == "About us", "get_content(57) reads the content")
check(meta and meta.etag == '"c57-1"', "the ETag is read")
check(meta and meta:schema_matches() == true, "the schema hash matches")
check(meta and meta.headers["x-seen-query"] == "lang=eng-GB", "the language is sent")
check(meta and meta.headers["x-seen-authorization"] == "Bearer expk_test", "the token is sent")

local _, err304 = client:get_content(57, { if_none_match = '"c57-1"' })
check(err304 and err304.not_modified == true, "If-None-Match gives not_modified")

local _, err404 = client:get_content(999)
check(err404 and err404.kind == "api" and err404.code == "not_found" and err404:is_not_found(), "404 is not_found")

local resolved, err_resolve = client:resolve("/about-us")
check(err_resolve == nil and resolved and resolved.id == 57, "resolve sends the alias as urlAlias and path")

local moved, err_move = client:editorial_location_move(59, { newParentNodeId = 2 })
check(err_move == nil and moved and moved.status == "DONE" and moved.nodeId == 59, "a POST sends its JSON body")

local _, err_bad = client:editorial_location_move(59, { newParentNodeId = 3 })
check(err_bad and err_bad.kind == "api" and err_bad.status == 400 and err_bad.code == "bad_request",
  "a problem answer to a POST")

local page = client:list_children(2, { limit = 2 })
check(page and page.total == 42 and #page.items == 2, "list_children reads a page")

local dead = exponentialcms.new({ base_url = "http://127.0.0.1:9/api/content/v1", timeout = 5 })
local _, err_dead = dead:get_version()
check(err_dead and err_dead.kind == "transport", "no server is a transport error")

-- luacheck: globals vim
if type(vim) == "table" then
  local done
  client:get_version({ callback = function(value, e) done = { value = value, err = e } end })
  check(done == nil, "the Neovim transport answers later, not at once")
  vim.wait(10000, function() return done ~= nil end, 20)
  check(done and done.err == nil and done.value.api == 1, "the Neovim transport answers through the callback")
end

if failures > 0 then
  print(failures .. " failure(s)")
  os.exit(1)
end
print("PASS all")
