-- Review a real branch without GitHub. A stub replaces gh so the test never uses the network.
local t = require("helpers")
local system = vim.system
local repo = vim.fn.tempname()

local function git(...)
  local cmd = { "git", "-c", "user.name=Review", "-c", "user.email=review@example.invalid", ... }
  local env = { GIT_CONFIG_GLOBAL = "/dev/null", GIT_CONFIG_SYSTEM = "/dev/null" }
  local result = system(cmd, { cwd = repo, env = env }):wait()
  assert(result.code == 0, result.stderr)
end

vim.system = function(cmd, opts, callback)
  if cmd[1] == "gh" then
    callback({ code = 1, stdout = "", stderr = "no pull requests found" })
    return { kill = function() end }
  end
  return system(cmd, opts, callback)
end

vim.fn.mkdir(repo, "p")
vim.fn.writefile({ "local ttl = 900", "return ttl" }, repo .. "/session.lua")
vim.fn.writefile({ "return true" }, repo .. "/removed.lua")
git("init", "--quiet", "-b", "main")
git("add", ".")
git("commit", "--quiet", "-m", "base")
git("checkout", "--quiet", "-b", "longer-session")
git("rm", "--quiet", "removed.lua")
vim.fn.writefile({ "local ttl = 1200", "return ttl" }, repo .. "/session.lua")
git("commit", "--quiet", "-am", "extend the session")
vim.fn.writefile({ "return {}" }, repo .. "/untracked.lua")

vim.cmd.cd(vim.fn.fnameescape(repo))
vim.cmd.edit("session.lua")
local buf = vim.api.nvim_get_current_buf()
t.key("<Space>gr")
t.wait_for(require("review").current, "The branch review did not start")
local files = require("review").current().files
assert(
  vim.deep_equal(files, { ["session.lua"] = "M", ["removed.lua"] = "D", ["untracked.lua"] = "A" }),
  vim.inspect(files)
)
assert(t.overlay(buf):find("local ttl = 900", 1, true), "Missing the line from the merge base")
