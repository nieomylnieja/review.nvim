local t = require("helpers")
local api = vim.api

t.demo()
local tab = api.nvim_get_current_tabpage()
t.key("<Space>go")
assert(api.nvim_get_current_tabpage() ~= tab, "The overview did not open in its own tab")
for _, file in ipairs({ "session.go", "session_test.go", "expired.go" }) do
  assert(t.text():find(file, 1, true), "The overview does not list " .. file)
end

t.key("gg]f")
local first = vim.fn.line(".")
t.key("]f")
assert(vim.fn.line(".") > first, "]f did not reach the next file")

t.key("q")
assert(api.nvim_get_current_tabpage() == tab, "q did not return to the review tab")
assert(require("review").current(), "Closing the overview ended the review")
