if vim.g.loaded_review then
  return
end
vim.g.loaded_review = true

require("review.highlights").setup()

vim.api.nvim_create_user_command("Review", function(opts)
  require("review").toggle(opts.args ~= "" and opts.args or nil, opts.bang)
end, { nargs = "?", bang = true, desc = "Toggle PR review in this worktree (! for local branch)" })

vim.api.nvim_create_user_command("ReviewDemo", function(opts)
  require("review").toggle(nil, true, opts.bang and "here" or "go")
end, { bang = true, desc = "Open the Go review demo (! for the current project file)" })
