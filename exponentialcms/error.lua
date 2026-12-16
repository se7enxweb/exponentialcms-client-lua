-- The error of a request: a table with kind and message, and for an answer of the server its status, the problem
-- details (RFC 9457: code, title, detail, request_id), Retry-After and the meta of the answer.
--
-- kind is one of:
--   "api"          an error answer with problem details (err.code, err.title, err.detail, err.request_id)
--   "status"       an error answer without problem details (err.body)
--   "not_modified" 304 to If-None-Match: the copy the caller has is current (err.not_modified is true)
--   "decode"       a 2xx answer that is not JSON
--   "transport"    no answer: connection, TLS, timeout
--   "invalid"      the call itself is wrong (a missing or invalid argument); nothing was sent

local Error = {}
Error.__index = Error

Error.__tostring = function(self)
  return "exponentialcms: " .. self.message
end

function Error.new(fields)
  local err = setmetatable(fields, Error)
  err.not_modified = err.kind == "not_modified"
  if not err.message then
    if err.kind == "api" then
      err.message = string.format("%s %d %s%s", err.operation or "request", err.status or 0,
        tostring(err.code), err.detail and (": " .. err.detail) or (err.title and (": " .. err.title) or ""))
    elseif err.kind == "status" then
      err.message = string.format("%s answered %d", err.operation or "request", err.status or 0)
    elseif err.kind == "not_modified" then
      err.message = string.format("%s: not modified (304)", err.operation or "request")
    else
      err.message = err.kind
    end
  end
  return err
end

-- 404: not there, or not readable for the caller.
function Error:is_not_found()
  return self.status == 404
end

-- 429: too many requests; err.retry_after says how many seconds to wait, when the server said.
function Error:is_rate_limited()
  return self.status == 429
end

-- 401 or 403.
function Error:is_unauthorized()
  return self.status == 401 or self.status == 403
end

function Error.is(value)
  return getmetatable(value) == Error
end

return Error
