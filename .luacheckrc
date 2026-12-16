std = "max"
max_line_length = 120
globals = {}
read_globals = { "ngx", "vim" }
files["exponentialcms/generated.lua"] = { max_line_length = false }
files["spec"] = { std = "+busted" }
exclude_files = { ".lua/**", ".luarocks/**", "lua_modules/**" }
