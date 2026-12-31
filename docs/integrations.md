# Integrations

These settings are optional.
Each one connects review.nvim to a plugin that you already use.

## NvimTree

The tree marks changed files without any setup.
This configuration also shows deleted files and colors the filenames.
`U` hides unchanged files, and `Enter` opens the original text of a deleted file.

```lua
{
  "nvim-tree/nvim-tree.lua",
  config = function()
    local api = require("nvim-tree.api")
    local review = require("review")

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
      renderer = { decorators = { Review, "Git", "Open", "Hidden", "Modified" } },
      filters = { custom = review.filter },
      on_attach = function(buf)
        api.config.mappings.default_on_attach(buf)
        vim.keymap.set("n", "U", review.tree.toggle_filter, { buffer = buf })
        vim.keymap.set("n", "<CR>", function()
          if not review.tree.open_deleted() then
            api.node.open.edit()
          end
        end, { buffer = buf })
      end,
    })
  end,
}
```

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
