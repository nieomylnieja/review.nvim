local function get(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false })
end

-- Every group that the plugin uses needs a default.
local root = vim.fn.fnamemodify(vim.env.TEST_FILE, ":p:h:h:h")
local files = vim.fn.globpath(root .. "/lua", "**/*.lua", false, true)
local seen = 0
for _, file in ipairs(files) do
  if not file:match("highlights%.lua$") then
    local text = table.concat(vim.fn.readfile(file), "\n")
    for name in text:gmatch('[":](Review%u%w+)') do
      if
        not vim.tbl_contains(
          { "ReviewProject", "ReviewThreadsChanged", "ReviewSigns", "ReviewBackground", "ReviewDemo" },
          name
        )
      then
        seen = seen + 1
        assert(next(get(name)), name .. " has no default in " .. file)
      end
    end
  end
end
assert(seen > 20, "The highlight scan found too few groups")

for _, scheme in ipairs({ "default", "habamax" }) do
  vim.cmd.colorscheme(scheme)
  local add, delete = get("ReviewDiffAdd").bg, get("ReviewDiffDelete").bg
  assert(add and delete and add ~= delete, scheme .. " cannot tell additions from deletions")
  assert(get("ReviewDiffAddText").bg ~= add, scheme .. " hides changed words")
end
local dark = get("ReviewBlock").bg
vim.o.background = "light"
vim.cmd.colorscheme("default")
assert(get("ReviewBlock").bg ~= dark, "The defaults did not follow the colorscheme")

vim.api.nvim_set_hl(0, "ReviewDiffAdd", { bg = 0x123456 })
require("review.highlights").setup()
assert(get("ReviewDiffAdd").bg == 0x123456, "The defaults replaced a user highlight")
