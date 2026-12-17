-- Percent-encoding of path segments and query values (RFC 3986: everything but the unreserved characters).

local M = {}

function M.encode(value)
  return (tostring(value):gsub("[^%w%-%._~]", function(ch)
    return string.format("%%%02X", string.byte(ch))
  end))
end

-- "a=1&b=2" from a list of { name, value } pairs, in order; a pair with encoded = true has its value
-- percent-encoded already (a list parameter: the values comma separated).
function M.query(pairs_list)
  local parts = {}
  for _, pair in ipairs(pairs_list) do
    parts[#parts + 1] = M.encode(pair[1]) .. "=" .. (pair.encoded and pair[2] or M.encode(pair[2]))
  end
  return table.concat(parts, "&")
end

return M
