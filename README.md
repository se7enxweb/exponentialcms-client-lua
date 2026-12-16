# exponentialcms-client (Lua)

The Lua client of the [Exponential](https://github.com/se7enxweb/exponential) content REST API
(`/api/content/v1`), generated from the kernel's headless contract: the OpenAPI 3.1 document every installation serves
at `/api/openapi.json` and the kernel keeps as `share/api/exponential-core.openapi.json` (copied to `schema/`, with
its source commit and schema hash in `schema/SOURCE.json`).

Lua 5.1, 5.2, 5.3, 5.4 and LuaJIT, with three transports:

| Transport | Where | Needs |
|---|---|---|
| `resty` | OpenResty / nginx: lua-resty-http on cosockets, the worker never blocks | `opm get ledgetech/lua-resty-http` |
| `luasocket` | plain Lua: LuaSocket, LuaSec for https (blocking) | `luarocks install luasocket luasec` |
| `nvim` | Neovim 0.10+: curl through `vim.system`, blocking or with a callback | `curl` |

The client picks the one for the runtime it runs in; `transport = "..."` picks one by hand, and a function or a table
with `request()` is a transport of your own. JSON goes through lua-cjson where it is installed (OpenResty has it,
Neovim has it as `vim.json`) and through dkjson (pure Lua, a dependency of the rock) otherwise.

Nothing in `exponentialcms/generated.lua` is written by hand: `scripts/generate.sh` generates it from the contract
(every schema with its fields, every operation with its parameters, the schema hash), and CI fails when the committed
file differs from what the contract generates. The Contract workflow takes the kernel's current contract every day,
validates it as OpenAPI 3.1, regenerates the client and opens a pull request.

## Install

```sh
luarocks install exponentialcms-client
```

Then the transport of your runtime (table above). Without LuaRocks, copy `exponentialcms/` onto your `package.path`.

## Use

```lua
local exponentialcms = require("exponentialcms")

local client = exponentialcms.new({
  base_url = "https://www.example.com/api/content/v1",
  language = "eng-GB",
  token = os.getenv("EXPONENTIAL_API_KEY"),
})

local page, err = client:list_children(2, { limit = 10, sort = "PUBLISHED", order = "DESC" })
if not page then error(tostring(err)) end
for _, item in ipairs(page.items) do
  print(item.id, item.name, item.classIdentifier)
  local image = exponentialcms.field(item, "image")
  if image then print("  image", image.url) end
end

local content, err2 = client:get_content(57)
if err2 and err2:is_not_found() then print("not there, or not readable") end
```

- Every operation of the contract is a method of the client: `list_classes`, `get_class`, `get_content`,
  `get_content_by_remote_id`, `get_location`, `list_children`, `resolve_path`, `search`, `get_version`,
  `get_open_api_document`. The required parameters are positional, in contract order; the optional ones go in a
  table after them by their snake_case name (`limit`, `offset`, `cursor`, `sort`, `order`, `class`, `depth`, `lang`,
  `image_aliases`, `if_none_match` ...). `client:call("listChildren", { location_id = 2, limit = 10 })` takes every
  argument by name.
- A call answers `value, err, meta`. `value` is the decoded JSON (nil on an error); `err` is an
  `exponentialcms.Error` with `kind` (`api`, `status`, `not_modified`, `decode`, `transport`, `invalid`), `status`,
  the problem details of the API (`code`, `title`, `detail`, `request_id`), `retry_after` and `message`
  (`tostring(err)` too); `err:is_not_found()`, `err:is_rate_limited()`, `err:is_unauthorized()` answer the usual
  questions. Arguments are checked against the contract (types, enums, ranges) before anything is sent.
- `meta` has the headers of the answer: `etag`, `schema` (`X-Exponential-Schema`), `cache_tags`, `request_id`,
  `rate_limit_remaining`, `retry_after`, `headers`. `meta:schema_matches()` compares the server's schema hash with
  `exponentialcms.SCHEMA_HASH`, the hash this client was generated from.
- ETag: pass `if_none_match = meta.etag` of an earlier answer; when the content is unchanged the answer is
  `nil, err` with `err.not_modified == true`, and the copy you have is current.
- `opts.callback = function(value, err, meta) end` hands the answer to a function: asynchronously with the Neovim
  transport (the editor does not wait), directly with the others.
- The options of `new`: `base_url`, `language`, `image_aliases` (string or list), `token` (a personal API key
  `expk_...` or an OAuth2 access token; without one the requests run as the anonymous user), `user_agent`, `timeout`
  (seconds, 30), `transport`, `keep_null` (keep JSON null as `exponentialcms.null` instead of leaving the key out).
- The fields of a content are keyed by the attribute identifier; `exponentialcms.field(content, name)` reads one.
  `exponentialcms.check("ContentPage", page)` checks a value against a schema of the contract;
  `exponentialcms.schemas` and `exponentialcms.operations` are the contract as data.

## OpenResty

[examples/openresty/nginx.conf](examples/openresty/nginx.conf) is a complete server: `GET /content/57` renders the
content as HTML, keeps the API's ETag in a shared dict and revalidates with `If-None-Match`, so an unchanged content
costs one 304. Make the client once per worker (`init_worker_by_lua_block`) and call it in any phase that has
cosockets (rewrite, access, content, timers).

```sh
EXPONENTIAL_BASE_URL=https://www.example.com/api/content/v1 openresty -p "$PWD/" -c examples/openresty/nginx.conf
```

For https set `lua_ssl_trusted_certificate` and a `resolver` (commented in the example).

## Neovim

[examples/nvim/plugin/exponential.lua](examples/nvim/plugin/exponential.lua) adds `:ExponentialContent {id}`, which
opens a content in a scratch buffer without blocking the editor:

```lua
vim.g.exponential_base_url = "https://www.example.com/api/content/v1"
vim.g.exponential_language = "eng-GB"
```

Put this repository on the runtimepath (any plugin manager), or install the rock with one that reads rockspecs.

## Your own classes

This client covers the kernel's core contract: the operations and value types every installation has. A class's
content comes as `Content` with its fields as JSON values. For the schemas of your site's own classes, point the
generator at its document: `scripts/generate.sh` with `schema/exponential-core.openapi.json` replaced by
`https://www.example.com/api/openapi.json`.

## Other clients

The same contract, generated for other platforms. The contract itself is described in the
[headless guides](https://github.com/se7enxweb/exponential/tree/main/doc/eng-us/headless) and on
[eZpedia](https://ezpedia.exponential.earth/en/exp/headless).

- Go: [github.com/se7enxweb/exponentialcms-client-go](https://pkg.go.dev/github.com/se7enxweb/exponentialcms-client-go)
- TypeScript: [@exponentialcms/client-typescript](https://www.npmjs.com/package/@exponentialcms/client-typescript) on npm
- Python: [exponentialcms-client](https://pypi.org/project/exponentialcms-client/) on PyPI
- Rust: [exponentialcms-client](https://crates.io/crates/exponentialcms-client) on crates.io
- Ruby: [exponentialcms-client](https://rubygems.org/gems/exponentialcms-client) on RubyGems
- Elixir and Erlang: [exponentialcms-client-elixir](https://github.com/se7enxweb/exponentialcms-client-elixir)
- Dart and Flutter: [exponentialcms_client](https://pub.dev/packages/exponentialcms_client) on pub.dev
- PHP: [se7enxweb/exponentialcms-client-php](https://packagist.org/packages/se7enxweb/exponentialcms-client-php) on Packagist
- Swift and Objective-C: [exponentialcms-client-swift](https://swiftpackageindex.com/se7enxweb/exponentialcms-client-swift) for Swift Package Manager
- C++/Qt (KDE): [exponentialcms-client-qt](https://github.com/se7enxweb/exponentialcms-client-qt)
- Vala/GObject (GNOME): [exponentialcms-client-vala](https://github.com/se7enxweb/exponentialcms-client-vala)
- Haiku: [exponentialcms-client-haiku](https://github.com/se7enxweb/exponentialcms-client-haiku), native C++ on the Network Kit
- Amiga: [exponentialcms-client-amiga](https://github.com/se7enxweb/exponentialcms-client-amiga), AmigaOS 3.x, 4.x and MorphOS
- A Flutter reader app built on the Dart client: [exponentialcms-example-flutter](https://github.com/se7enxweb/exponentialcms-example-flutter)

## Versions

The first version is 0.0.1 (the rockspec `exponentialcms-client-0.0.1-1.rockspec` and `exponentialcms.VERSION`). A
version is a tag `v<version>` on `main`; a published version is never changed or replaced. The supported Lua versions
only grow in a new version.

## Licensing

MIT OR LGPL-2.1-or-later OR GPL-2.0-or-later, at your choice. See [LICENSING.md](LICENSING.md).
