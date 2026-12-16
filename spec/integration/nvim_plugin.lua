-- The Neovim example plugin against spec/integration/mock_server.py:
--   nvim --headless -l spec/integration/nvim_plugin.lua
-- luacheck: globals vim
vim.g.exponential_base_url = "http://127.0.0.1:8090/api/content/v1"
vim.cmd("source examples/nvim/plugin/exponential.lua")
vim.cmd("ExponentialContent 57")
local done = vim.wait(10000, function() return vim.g.exponential_last_content == 57 end, 20)
local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
if not done or lines[1] ~= "# About us" then
  print("FAIL :ExponentialContent 57 did not open the content: " .. vim.inspect(lines))
  os.exit(1)
end
print("PASS :ExponentialContent 57 opened " .. lines[1] .. " (" .. #lines .. " lines)")
