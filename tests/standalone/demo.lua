local t = require("helpers")
local api = vim.api

local source = t.demo()
local before = t.text(source)
assert(api.nvim_buf_get_name(source):match("demo/session%.go$"))
assert(t.overlay(source):find("Can we warn users", 1, true), "Missing the sample discussion")
assert(t.overlay(source):find("remaining < 0", 1, true), "Missing the deleted line")
assert(t.has_highlight(source, "ReviewDiffAdd"), "Missing the added lines")

-- Save a draft on code, then find it again after the review restarts.
api.nvim_win_set_cursor(0, { 15, 0 })
t.key("<Space>ga")
assert(vim.bo.buftype == "acwrite", "Space g a did not open a draft")
api.nvim_buf_set_lines(0, 0, -1, false, { "A standalone draft" })
vim.cmd.write()
t.wait_for(function()
  return api.nvim_get_current_buf() == source
end, "The draft did not close")
assert(t.overlay(source):find("A standalone draft", 1, true), "The draft is missing after :w")

t.key("<Space>gr")
assert(not require("review").current(), "Space g r did not stop the review")
assert(not t.overlay(source):find("A standalone draft", 1, true), "The overlay outlived the review")
assert(vim.fn.maparg("<Space>ga", "n") == "", "A review mapping outlived the review")

t.demo()
assert(t.overlay(source):find("A standalone draft", 1, true), "The draft did not persist")
assert(t.text(source) == before and not vim.bo[source].modified, "The review changed the source file")

-- A comment saved on the last row of the window scrolls into view.
api.nvim_win_set_cursor(0, { 16, 0 })
vim.cmd("normal! zb")
t.key("<Space>ga")
api.nvim_buf_set_lines(0, 0, -1, false, { "A draft", "on the last row" })
vim.cmd.write()
t.wait_for(function()
  return api.nvim_get_current_buf() == source
end, "The draft on the last row did not close")
assert(t.overlay(source):find("on the last row", 1, true), "The draft on the last row is missing after :w")
assert(vim.fn.line(".") == 16, "The saved comment moved the cursor")
assert(t.cut_rows(0) == 0, "The window cuts off the saved comment")

-- Without 'wrap', the same holds when the cursor is past the width of the window.
vim.o.columns, vim.wo.wrap = 30, false
api.nvim_win_set_cursor(0, { 11, 0 })
vim.cmd("normal! zb$")
assert(vim.fn.winsaveview().leftcol > 0, "The line is not wider than the window")
t.key("<Space>ga")
api.nvim_buf_set_lines(0, 0, -1, false, { "A draft" })
vim.cmd.write()
t.wait_for(function()
  return api.nvim_get_current_buf() == source
end, "The draft in the narrow window did not close")
assert(vim.fn.line(".") == 11, "The comment in the narrow window moved the cursor")
assert(t.cut_rows(0) == 0, "The narrow window cuts off the saved comment")
