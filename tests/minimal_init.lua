-- A clean profile with the pinned plugins from .deps. The setup mirrors README.md.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local deps = root .. "/.deps/"
for _, name in ipairs({
  "trouble.nvim",
  "md-render.nvim",
  "nvim-tree.lua",
  "nvim-web-devicons",
  "gitsigns.nvim",
}) do
  assert(vim.uv.fs_stat(deps .. name), "Missing " .. name .. ". Run just install-deps.")
  vim.opt.runtimepath:append(deps .. name)
end
vim.opt.runtimepath:prepend(root)

vim.g.mapleader = " "
vim.g.loaded_netrw, vim.g.loaded_netrwPlugin = 1, 1
vim.o.termguicolors = true
vim.o.number = true
vim.o.signcolumn = "yes"
vim.o.swapfile = false

require("gitsigns").setup({})
require("trouble").setup({ focus = true })
require("review").setup({})

local review = require("review")
for key, action in pairs({
  gr = review.toggle,
  go = review.overview,
  gp = review.peek,
  gt = review.threads,
  gu = review.refresh,
}) do
  vim.keymap.set("n", "<leader>" .. key, function()
    action()
  end)
end

local api = require("nvim-tree.api")
local Review = api.Decorator:extend()
function Review:new()
  self.enabled = true
  self.highlight_range = "name"
  review.tree.prepare()
end
function Review:highlight_group(node)
  return review.tree.highlight_group(node)
end
require("nvim-tree").setup({
  renderer = { decorators = { Review, "Git", "Open", "Hidden", "Modified", "Bookmark", "Diagnostics" } },
  filters = { custom = review.filter },
  on_attach = function(buf)
    api.config.mappings.default_on_attach(buf)
    vim.keymap.set("n", "U", review.tree.toggle_filter, { buffer = buf, desc = "Toggle changed files" })
    vim.keymap.set("n", "<CR>", function()
      if not review.tree.open_deleted() then
        api.node.open.edit()
      end
    end, { buffer = buf, desc = "Open" })
  end,
})
vim.keymap.set("n", "<leader>e", api.tree.toggle)
