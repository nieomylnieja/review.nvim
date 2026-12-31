-- Messages must name the user's leader and must not mention keys that the plugin does not define.
local t = require("helpers")
local shown = {}
vim.notify = function(message)
  table.insert(shown, message)
end
vim.o.columns = 160

vim.g.mapleader = ","
local keys = require("review.keys")
assert(keys.hint("gt") == ", g t", keys.hint("gt"))
vim.g.mapleader = " "
assert(keys.hint("gt") == "Space g t", keys.hint("gt"))
vim.g.mapleader = nil
assert(keys.hint("gt") == "\\ g t", keys.hint("gt"))

for _, file in ipairs(vim.fn.globpath("lua", "**/*.lua", false, true)) do
  for _, line in ipairs(vim.fn.readfile(file)) do
    assert(not line:find("Space %a") or line:match("^%s*%-%-"), file .. " assumes a leader. " .. line)
  end
end

vim.g.mapleader = ","
local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
vim.system({ "git", "init", "--quiet", repo }):wait()
vim.cmd.cd(vim.fn.fnameescape(repo))
require("review").toggle(nil, true)
t.wait_for(require("review").current, "The review did not start")
local message = table.concat(shown, "\n")
assert(message:find(", g t threads", 1, true) and not message:find("tree", 1, true), message)
