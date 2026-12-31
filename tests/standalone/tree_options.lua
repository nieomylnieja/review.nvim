-- extend() must keep the options and the keymaps that the user already has.
local t = require("helpers")
local tree = require("nvim-tree.api")
local review = require("review").tree

local source =
  { filters = { custom = { "^go.mod$", "*.sum" }, dotfiles = true }, renderer = { decorators = { "Git" } } }
local before = vim.deepcopy(source)
local opts = review.extend(source)
assert(vim.deep_equal(source, before), "extend() changed the user's table")
assert(opts.filters.dotfiles, "extend() lost a filter")
assert(#opts.renderer.decorators == 2 and opts.renderer.decorators[2] == "Git", "extend() lost a decorator")
local root = vim.fn.getcwd()
assert(
  opts.filters.custom(root .. "/go.mod") and opts.filters.custom(root .. "/deep/go.sum"),
  "extend() lost a pattern"
)
assert(not opts.filters.custom(root .. "/session.go"), "A pattern hides the wrong file")
local custom = review.extend({
  filters = {
    custom = function(path)
      return path == "hidden"
    end,
  },
}).filters.custom
assert(custom("hidden") and not custom("shown"), "extend() lost the filter function")

local toggled = 0
require("nvim-tree").setup(review.extend({
  on_attach = function(buf)
    tree.config.mappings.default_on_attach(buf)
    vim.keymap.del("n", "<C-x>", { buffer = buf })
    vim.keymap.set("n", "gs", tree.node.open.horizontal, { buffer = buf, desc = "My split" })
    vim.keymap.set("n", "U", function()
      toggled = toggled + 1
    end, { buffer = buf })
  end,
}))
t.demo()
t.key("<Space>e")
t.wait_for(function()
  return t.text():find("expired.go", 1, true) ~= nil
end, "The tree does not list the deleted file")
assert(vim.fn.maparg("<C-x>", "n") == "", "extend() restored a deleted keymap")
assert(vim.fn.maparg("gs", "n", false, true).desc == "My split", "extend() lost a description")
t.key("U")
assert(toggled == 1, "extend() replaced the user's U")

local windows = #vim.api.nvim_tabpage_list_wins(0)
vim.fn.search("expired.go", "cw")
t.key("gs")
assert(
  vim.bo.readonly and t.text():find("func expired", 1, true),
  "A custom key did not open the deleted file"
)
assert(#vim.api.nvim_tabpage_list_wins(0) == windows + 1, "A custom split key did not open a split")
