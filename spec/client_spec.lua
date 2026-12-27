-- luacheck: std +busted
local exponentialcms = require("exponentialcms")
local json = require("exponentialcms.json")

local function fixture(name)
  local file = assert(io.open("spec/fixtures/" .. name, "rb"))
  local text = file:read("*a")
  file:close()
  return text
end

-- A transport that answers from a list and records every request.
local function fake(answers)
  local transport = { requests = {} }
  function transport.request(request)
    transport.requests[#transport.requests + 1] = request
    local answer = table.remove(answers, 1)
    if type(answer) == "string" then return nil, answer end
    return answer
  end
  return transport
end

local function client_with(answers, options)
  local transport = fake(answers)
  options = options or {}
  options.base_url = options.base_url or "https://www.example.com/api/content/v1/"
  options.transport = transport
  return exponentialcms.new(options), transport
end

local headers = {
  ["etag"] = '"c57-1"',
  ["x-exponential-schema"] = exponentialcms.SCHEMA_HASH,
  ["x-exponential-cache-tags"] = "c57, l59",
  ["x-request-id"] = "req-1",
  ["x-ratelimit-remaining"] = "99",
}

describe("the generated contract", function()
  it("has the schema hash of schema/SOURCE.json", function()
    local source = json.decode(fixture("../../schema/SOURCE.json"))
    assert.are.equal(source.schemaHash, exponentialcms.SCHEMA_HASH)
  end)

  it("makes a method of every operation", function()
    for _, op in ipairs(exponentialcms.operations) do
      assert.is_function(exponentialcms.Client[op.method], op.method)
    end
    assert.is_function(exponentialcms.Client.get_content)
    assert.is_function(exponentialcms.Client.list_children)
  end)

  it("has the version of the rockspec", function()
    local found = false
    for _, name in ipairs({ "exponentialcms-client-" .. exponentialcms.VERSION .. "-1.rockspec" }) do
      local file = io.open(name, "rb")
      if file then
        found = file:read("*a"):find('version = "' .. exponentialcms.VERSION .. '%-1"') ~= nil
        file:close()
      end
    end
    assert.is_true(found)
  end)
end)

describe("a request", function()
  it("reads a content", function()
    local client, transport = client_with({ { status = 200, headers = headers, body = fixture("content.json") } },
      { language = "eng-GB", image_aliases = { "large", "small" }, token = "expk_test" })
    local content, err, meta = client:get_content(57)
    assert.is_nil(err)
    assert.are.equal(57, content.id)
    assert.are.equal("About us", content.name)
    assert.are.equal("About us", exponentialcms.field(content, "title"))
    assert.is_nil(exponentialcms.field(content, "image"))
    assert.is_true(exponentialcms.check("Content", content))
    local intro = exponentialcms.field(content, "intro")
    assert.is_true(exponentialcms.check("RichText", intro))
    assert.are.equal("factbox", intro.customTags[1].name)
    assert.are.equal("Facts", intro.customTags[1].attributes[1].value)
    assert.are.equal("note", intro.customTags[1].children[1].name)
    assert.are.equal("Nested", intro.customTags[1].children[1].text)
    local request = transport.requests[1]
    assert.are.equal("GET", request.method)
    assert.are.equal("https://www.example.com/api/content/v1/content/57?lang=eng-GB&imageAliases=large%2Csmall",
      request.url)
    assert.are.equal("Bearer expk_test", request.headers["Authorization"])
    assert.are.equal(exponentialcms.USER_AGENT, request.headers["User-Agent"])
    assert.are.equal('"c57-1"', meta.etag)
    assert.are.same({ "c57", "l59" }, meta.cache_tags)
    assert.are.equal("req-1", meta.request_id)
    assert.are.equal(99, meta.rate_limit_remaining)
    assert.is_true(meta:schema_matches())
  end)

  it("lets a call set its own language", function()
    local client, transport = client_with({ { status = 200, headers = {}, body = fixture("content.json") } },
      { language = "eng-GB" })
    client:get_content(57, { lang = "ger-DE" })
    assert.are.equal("https://www.example.com/api/content/v1/content/57?lang=ger-DE", transport.requests[1].url)
  end)

  it("encodes path segments and query values", function()
    local client, transport = client_with({ { status = 200, headers = {}, body = fixture("content.json") },
      { status = 200, headers = {}, body = fixture("content.json") } })
    client:get_content_by_remote_id("a b/c?")
    client:resolve("/news/hello world")
    assert.are.equal("https://www.example.com/api/content/v1/content/remote/a%20b%2Fc%3F", transport.requests[1].url)
    assert.are.equal(
      "https://www.example.com/api/content/v1/resolve?urlAlias=%2Fnews%2Fhello%20world&path=%2Fnews%2Fhello%20world",
      transport.requests[2].url)
  end)

  it("sends list parameters comma separated", function()
    local client, transport = client_with({ { status = 200, headers = {}, body = "{}" },
      { status = 200, headers = {}, body = "{}" } })
    local _, err = client:access_check({ "content/read", "content/edit" })
    assert.is_nil(err)
    client:access_capabilities({ 2, 59 })
    assert.are.equal("https://www.example.com/api/content/v1/access/check?functions=content%2Fread,content%2Fedit",
      transport.requests[1].url)
    assert.are.equal("https://www.example.com/api/content/v1/access/capabilities?nodeIds=2,59",
      transport.requests[2].url)
    local value, invalid = client:access_capabilities({ 2, "three" })
    assert.is_nil(value)
    assert.are.equal("invalid", invalid.kind)
  end)

  it("sends a request body as JSON", function()
    local client, transport = client_with({ { status = 200, headers = {},
      body = '{"status":"DONE","contentId":57,"nodeId":59,"version":null}' } })
    local result, err = client:editorial_location_move(59, { newParentNodeId = 2 })
    assert.is_nil(err)
    assert.are.equal("DONE", result.status)
    assert.are.equal(59, result.nodeId)
    assert.is_true(exponentialcms.check("EditorialContentResult", result))
    local request = transport.requests[1]
    assert.are.equal("POST", request.method)
    assert.are.equal("https://www.example.com/api/content/v1/editorial/locations/59/move", request.url)
    assert.are.equal("application/json", request.headers["Content-Type"])
    assert.are.equal('{"newParentNodeId":2}', request.body)
    local _, missing = client:editorial_location_move(59)
    assert.are.equal("invalid", missing.kind)
    assert.are.equal(1, #transport.requests)
  end)

  it("sends an optional body and reads a problem answer to it", function()
    local client, transport = client_with({ { status = 403, headers = { ["content-type"] = "application/problem+json" },
      body = '{"type":"about:blank","title":"Forbidden","status":403,"code":"forbidden","detail":"Not allowed."}' } })
    local value, err = client:editorial_location_remove(59, { body = { moveToTrash = false } })
    assert.is_nil(value)
    assert.are.equal("api", err.kind)
    assert.are.equal(403, err.status)
    assert.are.equal("forbidden", err.code)
    assert.are.equal("DELETE", transport.requests[1].method)
    assert.are.equal('{"moveToTrash":false}', transport.requests[1].body)
  end)

  it("lists a page with the optional parameters", function()
    local client, transport = client_with({ { status = 200, headers = {}, body = fixture("page.json") } })
    local page, err = client:list_children(2, { limit = 2, sort = "PUBLISHED", order = "DESC", class = "article" })
    assert.is_nil(err)
    assert.are.equal(42, page.total)
    assert.are.equal(2, #page.items)
    assert.are.equal("ZXhwOjk=", page.nextCursor)
    assert.is_nil(page.links.prev)
    assert.is_true(exponentialcms.check("ContentPage", page))
    assert.are.equal(
      "https://www.example.com/api/content/v1/locations/2/children?limit=2&sort=PUBLISHED&order=DESC&class=article",
      transport.requests[1].url)
    assert.are.equal(800, exponentialcms.field(page.items[1], "image").width)
  end)

  it("runs an operation by name", function()
    local client, transport = client_with({ { status = 200, headers = {}, body = fixture("version.json") } })
    local version = client:call("getVersion")
    assert.are.equal(1, version.api)
    assert.is_true(exponentialcms.check("Version", version))
    assert.are.equal("https://www.example.com/api/content/v1/version", transport.requests[1].url)
  end)

  it("answers through a callback", function()
    local client = client_with({ { status = 200, headers = {}, body = fixture("version.json") } })
    local got
    client:get_version({ callback = function(value, err) got = { value, err } end })
    assert.are.equal(1, got[1].api)
    assert.is_nil(got[2])
  end)

  it("keeps null when asked", function()
    local client = client_with({ { status = 200, headers = {}, body = fixture("content.json") } }, { keep_null = true })
    local content = client:get_content(57)
    assert.are.equal(exponentialcms.null, content.fields.image)
    assert.is_true(json.is_null(content.fields.image))
  end)
end)

describe("ETag", function()
  it("sends If-None-Match and reads 304 as not_modified", function()
    local client, transport = client_with({ { status = 304, headers = { etag = '"c57-1"' }, body = "" } })
    local value, err, meta = client:get_content(57, { if_none_match = '"c57-1"' })
    assert.is_nil(value)
    assert.are.equal("not_modified", err.kind)
    assert.is_true(err.not_modified)
    assert.are.equal(304, err.status)
    assert.are.equal('"c57-1"', meta.etag)
    assert.are.equal('"c57-1"', transport.requests[1].headers["If-None-Match"])
  end)
end)

describe("an error", function()
  it("is an api error with the problem details", function()
    local client = client_with({ { status = 404, headers = { ["content-type"] = "application/problem+json" },
      body = fixture("not-found.json") } })
    local value, err = client:get_content(999)
    assert.is_nil(value)
    assert.are.equal("api", err.kind)
    assert.are.equal(404, err.status)
    assert.are.equal("not_found", err.code)
    assert.are.equal("Not found", err.title)
    assert.are.equal("No content with the id 999.", err.detail)
    assert.are.equal("req-4711", err.request_id)
    assert.is_true(err:is_not_found())
    assert.is_true(exponentialcms.Error.is(err))
    assert.matches("not_found", tostring(err))
  end)

  it("carries Retry-After", function()
    local client = client_with({ { status = 429, headers = { ["retry-after"] = "7" },
      body = '{"type":"about:blank","title":"Too many requests","status":429,"code":"rate_limited"}' } })
    local _, err = client:get_version()
    assert.is_true(err:is_rate_limited())
    assert.are.equal(7, err.retry_after)
  end)

  it("is a status error without problem details", function()
    local client = client_with({ { status = 502, headers = {}, body = "<html>Bad gateway</html>" } })
    local _, err = client:get_version()
    assert.are.equal("status", err.kind)
    assert.are.equal(502, err.status)
    assert.are.equal("<html>Bad gateway</html>", err.body)
  end)

  it("is a decode error for a 2xx answer that is not JSON", function()
    local client = client_with({ { status = 200, headers = {}, body = "not json" } })
    local _, err = client:get_version()
    assert.are.equal("decode", err.kind)
  end)

  it("is a transport error without an answer", function()
    local client = client_with({ "connection refused" })
    local _, err = client:get_version()
    assert.are.equal("transport", err.kind)
    assert.matches("connection refused", err.message)
  end)

  it("is invalid before anything is sent", function()
    local client, transport = client_with({})
    local cases = {
      { client:get_content() },
      { client:get_content(1.5) },
      { client:get_content("57") },
      { client:list_children(2, { sort = "SIZE" }) },
      { client:list_children(2, { depth = 11 }) },
      { client:list_children(2, { limit = 0 }) },
      { client:list_children(2, { unknown = 1 }) },
      { client:call("deleteEverything") },
    }
    for _, case in ipairs(cases) do
      assert.is_nil(case[1])
      assert.are.equal("invalid", case[2].kind)
    end
    assert.are.equal(0, #transport.requests)
  end)

  it("refuses a base URL that is not http or https", function()
    assert.has_error(function() exponentialcms.new({ base_url = "ftp://example.com" }) end)
    assert.has_error(function() exponentialcms.new({}) end)
  end)
end)

describe("the JSON backends", function()
  for _, name in ipairs({ "cjson", "dkjson" }) do
    it("decode the same with " .. name, function()
      local ok = pcall(json.use, name)
      if not ok then
        pending(name .. " is not installed")
        return
      end
      local value = json.decode('{"a":null,"b":[1,null,3],"c":{"d":"e"}}')
      assert.are.equal(json.null, value.a)
      assert.are.equal(json.null, value.b[2])
      assert.are.equal(3, value.b[3])
      json.strip_null(value)
      assert.is_nil(value.a)
      assert.are.equal(json.null, value.b[2])
      assert.are.equal("e", value.c.d)
      assert.is_nil(json.decode("{nope"))
    end)
  end
end)

describe("the JSON encoder", function()
  it("writes request bodies", function()
    assert.are.equal('{"a":[1,2.5,"x"],"b":{},"c":null,"d":true,"e":"q\\"\\n"}',
      json.encode({ e = 'q"\n', d = true, c = json.null, b = {}, a = { 1, 2.5, "x" } }))
    assert.are.equal("[]", json.encode(json.array({})))
    assert.is_nil(json.encode({ [true] = 1 }))
    assert.is_nil(json.encode({ f = function() end }))
  end)
end)

describe("the transports", function()
  it("parse curl headers to the last block", function()
    local parse = require("exponentialcms.transport.nvim")._parse_headers
    local status, h = parse("HTTP/1.1 100 Continue\r\n\r\nHTTP/2 200\r\nETag: \"x\"\r\nX-Request-Id: r\r\n\r\n")
    assert.are.equal(200, status)
    assert.are.equal('"x"', h.etag)
    assert.are.equal("r", h["x-request-id"])
  end)

  it("pick LuaSocket in plain Lua", function()
    assert.are.equal("luasocket", exponentialcms.default_transport())
  end)
end)
