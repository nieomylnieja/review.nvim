local t = require("helpers")

t.demo()
vim.cmd.edit("session_test.go")
local buf = vim.api.nvim_get_current_buf()
t.wait_for(function()
  return t.overlay(buf):find("│ Active ├", 1, true)
end, "The Mermaid diagram did not render. Run bun install and check that bun is on PATH.")
assert(not t.overlay(buf):find("flowchart LR", 1, true), "The diagram source is still visible")
