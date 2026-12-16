-- What the headers of an answer say: status, ETag, schema hash, cache tags, request id, rate limit.

local generated = require("exponentialcms.generated")

local Meta = {}
Meta.__index = Meta

local function split_tags(value)
  local tags = {}
  if value then
    for tag in tostring(value):gmatch("[^%s,]+") do
      tags[#tags + 1] = tag
    end
  end
  return tags
end

-- headers: a table with lower-case names.
function Meta.new(status, headers)
  headers = headers or {}
  local remaining = tonumber(headers["x-ratelimit-remaining"] or "")
  return setmetatable({
    status = status,
    etag = headers["etag"],
    schema = headers["x-exponential-schema"],
    cache_tags = split_tags(headers["x-exponential-cache-tags"]),
    request_id = headers["x-request-id"],
    rate_limit_remaining = remaining,
    retry_after = tonumber(headers["retry-after"] or ""),
    headers = headers,
  }, Meta)
end

-- Does the server's schema hash (X-Exponential-Schema) match the one this client was generated from? nil when the
-- answer did not say.
function Meta:schema_matches()
  if not self.schema then return nil end
  return self.schema == generated.SCHEMA_HASH
end

return Meta
