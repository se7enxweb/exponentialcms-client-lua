# Changelog

## 0.0.2

- Updated: The client is generated from the kernel's core contract `share/api/exponential-core.openapi.json`
  (schema `32822b8b68a6`, published by se7enxweb/exponential since `d867300022`, before `da5fb4df49c5`), the read API with the editorial, media and access feature sets. The scripts take
  `CONTRACT=core|extended` (default core).
- Added: The operations of the editorial, media and access feature sets: drafts, versions, diff, locks, locations,
  translations, approval, scheduling, preview tokens, uploads, image aliases and focal points, access checks.
- Updated: `GET /resolve` takes `urlAlias`; `path` is deprecated and still accepted.
- Updated: `Content` is one object schema instead of an `allOf`, every cacheable GET takes `If-None-Match`, and eztags
  fields carry `<field>_tags`.
- Added: Every operation of the contract is a method, POST, PUT, PATCH and DELETE too: the generated table carries the HTTP method and the request body; a required body is the argument after the parameters, an optional one the option `body`, sent as `application/json` by every transport (LuaSocket, lua-resty-http, Neovim).
- Added: `exponentialcms.json.encode` (plain Lua, the same with every backend) and `exponentialcms.json.array`; list parameters (`style: form, explode: false`) take a table and are sent comma separated; a `oneOf` of several shapes or a list of several types is checked as any JSON value; validation keywords are read and left to the API.
- Added: `client:resolve(alias)` sends the alias as `urlAlias` and as `path`, which kernels from before `urlAlias` require; the stand-in server of the integration tests expects both, and answers a POST with a body.
- Updated: The rockspec is `exponentialcms-client-0.0.2-1.rockspec`. The Contract workflow authenticates the kernel API call with the workflow token, and a run dispatched on a branch commits the regenerated client to that branch.

## 0.0.1

- Added: The Lua client of the content REST API `/api/content/v1`, generated from the kernel's core contract
  (OpenAPI 3.1, schema da5fb4df49c5): every schema and every operation as data, and a client method for every
  operation, with its arguments checked against the contract before anything is sent.
- Added: Lua 5.1, 5.2, 5.3, 5.4 and LuaJIT; transports for OpenResty (lua-resty-http on cosockets), plain Lua
  (LuaSocket and LuaSec) and Neovim (curl through `vim.system`, with a callback that does not block the editor);
  JSON through lua-cjson, or dkjson where cjson is not installed.
- Added: Results as `value, err, meta`: errors with the RFC 9457 problem details of the API and `Retry-After`, 304 to
  `If-None-Match` as `not_modified`, and the headers of an answer (ETag, schema hash, cache tags, request id).
- Added: The examples: an OpenResty server that renders content and revalidates it with the ETag, and a Neovim plugin
  with `:ExponentialContent`.
- Added: CI validates the contract, checks that the generated client is current, runs luacheck and the busted tests
  on Lua 5.1 to 5.4 and LuaJIT, the transports against a stand-in server, the OpenResty example in the official image
  and the Neovim plugin; the Contract workflow regenerates the client from the kernel's current contract and opens a
  pull request; the Release workflow publishes a tag as a GitHub release and on luarocks.org.
