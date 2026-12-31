local t = require("helpers")
local api = vim.api

local source = t.demo()
local win = api.nvim_get_current_win()
t.key("<Space>gt")
t.wait_for(function()
  return vim.bo.filetype == "trouble" and t.text():find("The new test covers", 1, true)
end, "Trouble does not list the resolved thread")
t.key("<Space>gt")
t.wait_for(function()
  return not require("trouble").is_open("review")
end, "Space g t did not close Trouble")

api.nvim_set_current_win(win)
vim.fn.search("idleTimeout", "cw")
t.key("j")
assert(api.nvim_get_current_win() ~= win, "j did not enter the discussion")
assert(t.text():find("preserve any unsaved input", 1, true), "The discussion lost its reply")
t.key("q")
assert(api.nvim_get_current_buf() == source, "q did not return to the source")

t.key("za")
assert(not t.overlay(source):find("preserve any unsaved input", 1, true), "za did not fold the discussion")

-- A jump from the list scrolls the whole discussion into view, also after its diagram arrives.
vim.o.lines = 40
t.key("<Space>gt")
t.wait_for(function()
  return vim.bo.filetype == "trouble" and vim.fn.search("Idle timeout", "cw") > 0
end, "Trouble does not list the thread with the diagram")
-- The centered line leaves too few rows for the discussion, but the window has enough.
api.nvim_win_set_height(win, 16)
t.key("<CR>")
t.wait_for(function()
  return t.overlay(0):find("│ Active ├", 1, true)
end, "The Mermaid diagram did not render. Run bun install and check that bun is on PATH.")
assert(api.nvim_get_current_win() == win and vim.fn.line(".") == 8, "The jump did not land on the thread")
assert(t.cut_rows(win) == 0, "The window cuts off the discussion after the jump")
