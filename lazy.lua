return {
  "review.nvim",
  dependencies = { "folke/trouble.nvim", { "delphinus/md-render.nvim", version = "*" } },
  build = "bun install --frozen-lockfile --ignore-scripts",
}
