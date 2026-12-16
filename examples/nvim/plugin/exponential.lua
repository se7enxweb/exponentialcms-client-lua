-- :ExponentialContent {id}: opens a content of an Exponential site in a scratch buffer (name, class, location and
-- its fields as JSON), read without blocking the editor (curl through vim.system).
--
-- Settings (init.lua):
--   vim.g.exponential_base_url = "https://www.example.com/api/content/v1"
--   vim.g.exponential_language = "eng-GB"            -- optional
--   EXPONENTIAL_API_KEY in the environment            -- optional, a personal API key expk_...
--
-- Install the client with a plugin manager that reads rockspecs (rocks.nvim, lazy.nvim with luarocks), or put this
-- repository on the runtimepath: the plugin then finds exponentialcms/ at the root of the repository.

-- luacheck: globals vim

local function load_client()
  local ok, exponentialcms = pcall(require, "exponentialcms")
  if ok then return exponentialcms end
  local here = debug.getinfo(1, "S").source:gsub("^@", "")
  local root = vim.fn.fnamemodify(here, ":p:h:h:h:h")
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
  return require("exponentialcms")
end

local function show(lines, name)
  vim.cmd("botright new")
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].modifiable = false
  return buf
end

local function render(content)
  local lines = {
    "# " .. content.name,
    "",
    "- id: " .. tostring(content.id) .. " (" .. tostring(content.classIdentifier) .. ")",
    "- language: " .. tostring(content.language),
    "- url: " .. tostring(content.url),
    "- modified: " .. tostring(content.modified),
    "",
    "## Fields",
    "",
  }
  local names = vim.tbl_keys(content.fields or {})
  table.sort(names)
  for _, name in ipairs(names) do
    lines[#lines + 1] = "- " .. name .. ": " .. vim.json.encode(content.fields[name])
  end
  return lines
end

vim.api.nvim_create_user_command("ExponentialContent", function(command)
  local id = tonumber(command.args)
  if not id then
    vim.notify("ExponentialContent: give a content id", vim.log.levels.ERROR)
    return
  end
  local base = vim.g.exponential_base_url
  if not base or base == "" then
    vim.notify("ExponentialContent: set vim.g.exponential_base_url", vim.log.levels.ERROR)
    return
  end
  local exponentialcms = load_client()
  local client = exponentialcms.new({
    base_url = base,
    language = vim.g.exponential_language,
    token = os.getenv("EXPONENTIAL_API_KEY"),
    transport = "nvim",
  })
  client:get_content(id, {
    callback = function(content, err)
      if err then
        vim.notify("ExponentialContent: " .. err.message, vim.log.levels.ERROR)
        return
      end
      show(render(content), "exponential://content/" .. id)
      vim.g.exponential_last_content = id
    end,
  })
end, { nargs = 1, desc = "Open a content of an Exponential site" })
