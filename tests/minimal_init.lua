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
require("trouble").setup({})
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

require("nvim-tree").setup(review.tree.extend())
vim.keymap.set("n", "<leader>e", require("nvim-tree.api").tree.toggle)
