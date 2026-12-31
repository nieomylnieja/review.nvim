local t = require("helpers")
local api = vim.api

local source = t.demo()
local function enter()
  api.nvim_win_set_cursor(0, { 8, 0 })
  t.key("j")
  assert(vim.b.review_source_win, "j did not enter the discussion")
end

-- Without user mappings, these are ordinary motions and must not leave the comment.
for _, keys in ipairs({ "H", "L", "<C-h>", "<C-j>", "<C-k>", "<C-l>" }) do
  vim.cmd("vsplit")
  enter()
  t.key(keys)
  assert(vim.b.review_source_win, keys .. " left the comment without a user mapping")
  t.key("q")
  vim.cmd("only")
end

-- With a user mapping, the key runs in the source window.
local ran
vim.keymap.set("n", "L", function()
  ran = api.nvim_get_current_buf()
end)
enter()
t.key("L")
assert(ran == source and not vim.b.review_source_win, "The user's L did not run in the source window")
