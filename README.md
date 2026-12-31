# review.nvim

Review GitHub pull requests in Neovim, in the files that you already have open.
Your LSP, Tree-sitter, keymaps and splits keep working.

![Read a discussion, select lines and save a comment with a diagram](assets/review.gif)

- Read, write, resolve and submit review threads next to the code.
- See the diff inline, with word-level changes and syntax colors.
- Review a branch before it has a pull request. Comments stay local.
- Your comments stay pending until you submit the review.

## Requirements

- Neovim 0.12 or later and a [Nerd Font](https://www.nerdfonts.com/)
- [GitHub CLI](https://cli.github.com/), signed in with `gh auth login`
- [Bun](https://bun.sh/) to draw Mermaid diagrams
- WezTerm, `jq`, `curl` and FFmpeg to preview images (optional)

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "nieomylnieja/review.nvim",
  event = { "BufReadPost", "BufNewFile" },
  cmd = { "Review", "ReviewDemo" },
  dependencies = {
    { "folke/trouble.nvim", opts = {} },
    {
      "nvim-tree/nvim-tree.lua",
      opts = function(_, opts) return require("review.tree").extend(opts) end,
    },
    { "lewis6991/gitsigns.nvim", opts = {} },
  },
  keys = {
    { "<leader>gr", function() require("review").toggle() end, desc = "Toggle review" },
    { "<leader>go", function() require("review").overview() end, desc = "Review overview" },
    { "<leader>gp", function() require("review").peek() end, desc = "Preview thread" },
    { "<leader>gt", function() require("review").threads() end, desc = "List threads" },
    { "<leader>gu", function() require("review").refresh() end, desc = "Refresh review" },
  },
  opts = {},
}
```

Run `:ReviewDemo` to try every feature on sample code, without GitHub.

## Use

Check out the pull request branch and open a file.
Gitsigns detects the branch, and speech bubbles mark the lines with open threads.
Press `<leader>gr` to start the review.

| Command | Compare the worktree with |
| --- | --- |
| `:Review` | The pull request, or the default branch if there is none |
| `:Review!` | The default branch, without GitHub |
| `:Review origin/release` | The ref that you name, without GitHub |

### Overview

`<leader>go` shows every changed file in one buffer.

![Scroll through all changed files in one buffer](assets/overview.gif)

### Files and threads

NvimTree shows the status of each file, including deleted files.
`U` hides the unchanged files.
`<leader>gt` lists every thread in Trouble.

![Filter the file tree and jump to a thread](assets/threads.gif)

### Markdown

Comments render as Markdown, and Mermaid diagrams draw as text.
In WezTerm, `<leader>gi` previews an attached image.

![Read a comment with a diagram and preview its image](assets/markdown.gif)

## Keymaps

You choose the five keys in the install example.
The plugin adds these during a review:

| Key | Action |
| --- | --- |
| `<leader>ga` | Comment on the line or selection, reply or edit |
| `<leader>gd` | Delete your pending comment |
| `<leader>gs` | Submit the review |
| `<leader>gR` | Resolve or reopen the thread |
| `<leader>gv` | Mark the file as viewed on GitHub |
| `<leader>gi`, `<leader>gx` | Preview the image, or open it in another program |
| `j`, `k` | Move into and out of a discussion |
| `za`, `zM`, `zR` | Fold one discussion, or close or open all |
| `]f`, `[f`, `]c`, `[c` | Next or previous file or change in the overview |
| `q` | Return to the code |

`:w` saves a comment to your pending GitHub review.
Only `<leader>gs` publishes it, after you confirm.
Resolving a thread and marking a file as viewed take effect on GitHub at once.
If GitHub does not confirm a save, the comment stays on disk as `◇ local`.
To retry, edit the comment and run `:w` again.

## Configure

Set the initial fold state of each kind of thread:

```lua
opts = {
  folds = { unresolved = "open", pending = "open", resolved = "closed", outdated = "closed" },
}
```

The colors follow your colorscheme.
To change one, define its [highlight group](lua/review/highlights.lua).

See [Integrations](docs/integrations.md) for your own NvimTree setup
and for lualine, bufferline and dressing.

## Develop

The checks run in [devbox](https://github.com/jetify-com/devbox),
locally and in CI.

```shell
devbox shell
just check   # Lint, formatting and spelling
just test    # Tests in a clean Neovim profile
just format
just record  # Render the GIFs again
```

## License

[Mozilla Public License 2.0](LICENSE)
