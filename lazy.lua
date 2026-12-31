return {
  "nieomylnieja/review.nvim",
  dependencies = {
    "folke/trouble.nvim",
    "nvim-tree/nvim-tree.lua",
    { "delphinus/md-render.nvim", version = "*" },
  },
  build = "bun install --frozen-lockfile --ignore-scripts",
}
