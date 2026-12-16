rockspec_format = "3.0"
package = "exponentialcms-client"
version = "0.0.1-1"
source = {
  url = "git+https://github.com/se7enxweb/exponentialcms-client-lua.git",
  tag = "v0.0.1",
}
description = {
  summary = "Lua client of the Exponential CMS content REST API, generated from the kernel's headless contract",
  detailed = [[
The Lua client of the Exponential content REST API (/api/content/v1), generated from the kernel's core contract
(OpenAPI 3.1). Lua 5.1 to 5.4 and LuaJIT; transports for OpenResty (lua-resty-http on cosockets), plain Lua
(LuaSocket and LuaSec) and Neovim (curl through vim.system). JSON through lua-cjson, or dkjson where cjson is not
installed. Results are value, err, meta, with the RFC 9457 problem details of the API and ETag support.
]],
  homepage = "https://github.com/se7enxweb/exponentialcms-client-lua",
  license = "MIT OR LGPL-2.1-or-later OR GPL-2.0-or-later",
  labels = { "http", "rest", "cms", "openresty", "neovim" },
}
dependencies = {
  "lua >= 5.1, < 5.5",
  "dkjson >= 2.5",
}
test_dependencies = {
  "busted",
}
test = {
  type = "busted",
}
build = {
  type = "builtin",
  modules = {
    ["exponentialcms"] = "exponentialcms/init.lua",
    ["exponentialcms.generated"] = "exponentialcms/generated.lua",
    ["exponentialcms.json"] = "exponentialcms/json.lua",
    ["exponentialcms.url"] = "exponentialcms/url.lua",
    ["exponentialcms.error"] = "exponentialcms/error.lua",
    ["exponentialcms.meta"] = "exponentialcms/meta.lua",
    ["exponentialcms.transport.luasocket"] = "exponentialcms/transport/luasocket.lua",
    ["exponentialcms.transport.resty"] = "exponentialcms/transport/resty.lua",
    ["exponentialcms.transport.nvim"] = "exponentialcms/transport/nvim.lua",
  },
  copy_directories = { "examples" },
}
