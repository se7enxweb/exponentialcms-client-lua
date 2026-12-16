# Changelog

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
