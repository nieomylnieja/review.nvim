local api = vim.api
local M = {}

local function color(name, key, fallback)
  return api.nvim_get_hl(0, { name = name, link = false })[key] or fallback
end

local function blend(top, bottom, alpha)
  local result = 0
  for _, shift in ipairs({ 16, 8, 0 }) do
    local a = bit.band(bit.rshift(top, shift), 0xff)
    local b = bit.band(bit.rshift(bottom, shift), 0xff)
    result = result * 256 + math.floor(a * alpha + b * (1 - alpha) + 0.5)
  end
  return result
end

-- Derive tints from the colorscheme. Linking to DiffAdd or DiffDelete would hide the
-- syntax colors in the many schemes that set a foreground there.
local function define()
  local dark = vim.o.background == "dark"
  local fg = color("Normal", "fg", dark and 0xe0e2ea or 0x14161b)
  local bg = color("Normal", "bg", dark and 0x14161b or 0xe0e2ea)
  local muted = color("Comment", "fg", blend(fg, bg, 0.6))
  local info = color("DiagnosticInfo", "fg", fg)
  local warn = color("DiagnosticWarn", "fg", fg)
  local added = color("Added", "fg", dark and 0xb3f6c0 or 0x005523)
  local removed = color("Removed", "fg", dark and 0xffc0b9 or 0x590008)
  local code = color("String", "fg", fg)
  local groups = {
    ReviewBlock = { fg = fg, bg = blend(fg, bg, 0.05) },
    ReviewCursorLine = { bg = blend(fg, bg, 0.1) },
    ReviewDraft = { link = "ReviewBlock" },
    ReviewRange = { bg = blend(info, bg, 0.15) },
    ReviewOpen = { fg = info, bold = true },
    ReviewPending = { fg = warn },
    ReviewResolved = { fg = muted },
    ReviewAuthor = { fg = color("Identifier", "fg", fg), bold = true },
    ReviewTime = { fg = muted },
    ReviewDivider = { fg = muted },
    ReviewFold = { fg = muted },
    ReviewComment = { fg = fg },
    ReviewHeading = { fg = color("Title", "fg", fg), bold = true },
    ReviewBold = { fg = fg, bold = true },
    ReviewItalic = { fg = fg, italic = true },
    ReviewStrike = { fg = muted, strikethrough = true },
    ReviewQuote = { fg = muted, italic = true },
    ReviewLink = { fg = info, underline = true },
    ReviewImage = { fg = info, underline = true },
    ReviewCode = { fg = code },
    ReviewDiagram = { fg = code },
    ReviewDiffAdd = { bg = blend(added, bg, 0.15) },
    ReviewDiffAddText = { bg = blend(added, bg, 0.35) },
    ReviewDiffDelete = { bg = blend(removed, bg, 0.15) },
    ReviewDiffDeleteText = { bg = blend(removed, bg, 0.35) },
    ReviewDiffDeleteNr = { fg = removed },
    ReviewFile = { fg = fg },
    ReviewViewed = { fg = muted },
    ReviewTreeAdded = { fg = added },
    ReviewTreeChanged = { fg = warn },
    ReviewTreeRenamed = { fg = info },
    ReviewTreeDeleted = { fg = removed, strikethrough = true },
  }
  for name, spec in pairs(groups) do
    -- Keep any group that the colorscheme or the user already defined.
    spec.default = true
    api.nvim_set_hl(0, name, spec)
  end
end

function M.setup()
  define()
  api.nvim_create_autocmd("ColorScheme", {
    group = api.nvim_create_augroup("ReviewHighlights", { clear = true }),
    callback = define,
  })
end

return M
