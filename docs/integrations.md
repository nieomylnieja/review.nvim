# Integrations

These settings are optional.
Each one connects review.nvim to a plugin that you already use.

## NvimTree

`require("review.tree").extend()` adds the review features to your NvimTree options.
Pass your options through it, and it keeps your filters, decorators and keymaps:

```lua
{
  "nvim-tree/nvim-tree.lua",
  config = function()
    require("nvim-tree").setup(require("review.tree").extend({
      filters = { dotfiles = true },
    }))
  end,
}
```

- Changed filenames get their own colors, and deleted files appear in their folders.
- Keys that you map to an `api.node.open` function also open deleted files.
- `U` hides the unchanged files during a review,
  unless you map it to something else.

## Keys in comments

If you have mapped `H`, `L`, `Ctrl-h`, `Ctrl-j`, `Ctrl-k` or `Ctrl-l`,
these keys run your mappings from the source window.
Use this to change the buffer or the split from a comment.
Keys that you have not mapped move the cursor in the comment.

## Statusline

A comment opens in a floating window, which takes the focus from your file.
In that window, `vim.b.review_source_win` holds the ID of the source window.
Use it to keep the position and the diagnostics of your file on a global statusline.

```lua
{
  "nvim-lualine/lualine.nvim",
  opts = {
    options = {
      globalstatus = true,
      ignore_focus = function()
        return vim.b.review_source_win ~= nil
      end,
    },
  },
}
```

## Bufferline

Draw the buffer list from the source window, so that your file stays selected.

```lua
{
  "akinsho/bufferline.nvim",
  config = function()
    require("bufferline").setup()
    function _G.review_bufferline()
      local source = vim.b.review_source_win
      if source and vim.api.nvim_win_is_valid(source) then
        return vim.api.nvim_win_call(source, _G.nvim_bufferline)
      end
      return _G.nvim_bufferline()
    end
    vim.o.tabline = "%!v:lua.review_bufferline()"
  end,
}
```

## Comment menus

The plugin asks what to do with a comment through `vim.ui.select`.
It passes `kind = "review_comment"`, so you can give these menus their own style.
With dressing.nvim, this opens a small menu next to the comment:

```lua
{
  "stevearc/dressing.nvim",
  opts = {
    select = {
      get_config = function(opts)
        if opts.kind == "review_comment" then
          return { backend = "builtin", builtin = { relative = "cursor", min_height = 2 } }
        end
      end,
    },
  },
}
```
