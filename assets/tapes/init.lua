-- Extend the test profile with a colorscheme and Go syntax colors for the README GIFs.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local go = root .. "/.deps/tree-sitter-go"
vim.opt.runtimepath:append(root .. "/.deps/nord.nvim")
vim.o.background = "dark"
vim.cmd.colorscheme("nord")
-- The selection of the colorscheme is hard to see on a diff line in a GIF.
vim.api.nvim_set_hl(0, "Visual", { bg = "#445771" })
dofile(root .. "/tests/minimal_init.lua")

vim.treesitter.language.add("go", { path = go .. "/go.so" })
vim.treesitter.query.set(
  "go",
  "highlights",
  table.concat(vim.fn.readfile(go .. "/queries/highlights.scm"), "\n")
)
vim.api.nvim_create_autocmd("FileType", {
  pattern = "go",
  callback = function()
    vim.treesitter.start()
  end,
})
vim.o.laststatus = 3
vim.o.showtabline = 0
vim.o.showmode = false
vim.o.showcmd = false
vim.o.ruler = false
vim.o.scrolloff = 4
vim.o.cursorline = true
vim.opt.fillchars:append({ eob = " " })
