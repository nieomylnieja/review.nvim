local t = require("helpers")

t.demo()
t.key("<Space>e")
local function shown(name)
  return function()
    return t.text():find(name, 1, true) ~= nil
  end
end
t.wait_for(shown("expired.go"), "The tree does not list the deleted file")
assert(shown("policy.go")(), "The tree hides unchanged files by default")

t.key("U")
t.wait_for(function()
  return not shown("policy.go")()
end, "U did not hide unchanged files")
assert(shown("expired.go")() and shown("session.go")(), "U hid a changed file")

vim.fn.search("expired.go", "cw")
t.key("<CR>")
assert(vim.bo.readonly and t.text():find("func expired", 1, true), "Enter did not open the deleted file")
