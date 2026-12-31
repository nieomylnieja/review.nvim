local image = require("review.image")
local mermaid = require("review.mermaid")
local syntax = require("review.syntax")
local M = {}

local styles = {
  Bold = "ReviewBold",
  Italic = "ReviewItalic",
  DiagnosticDeprecated = "ReviewStrike",
  MdRenderInlineCode = "ReviewCode",
  Underlined = "ReviewLink",
  FloatBorder = "ReviewDivider",
  String = "ReviewCode",
}

-- md-render returns byte ranges. Both virtual lines and the reader need the same
-- ordered text chunks, including the unstyled text between those ranges.
local function chunks(text, groups)
  local colors = {}
  for _, group in ipairs(groups or {}) do
    local last = group.end_col == -1 and #text or math.min(group.end_col, #text)
    local color = styles[group.hl] or (group.hl:match("^MdRenderH%d$") and "ReviewHeading") or group.hl
    if group.hl == "FloatBorder" and group.col == 0 and text:sub(1, group.end_col) == "│ " then
      color = "ReviewQuote"
    end
    for i = group.col + 1, last do
      colors[i] = color
    end
  end
  local result, first = {}, 1
  for i = 1, #text do
    if i == #text or colors[i] ~= colors[i + 1] then
      table.insert(result, { text:sub(first, i), colors[i] or "ReviewComment" })
      first = i + 1
    end
  end
  return result
end

-- Reuse the same Tree-sitter captures as deleted code, without creating any buffers.
local function code(block, spans)
  local lines = block.source_lines
  local lang = vim.treesitter.language.get_lang(block.language) or block.language
  local state = { lang = lang, before = table.concat(lines, "\n"), syntax = {} }
  for i, edges in ipairs(syntax.rows(state, lines, 1, #lines)) do
    if edges then
      local row = spans[block.start_line + i]
      for col, captures in pairs(edges) do
        for _, capture in ipairs(captures) do
          table.insert(row, {
            col = col + (block.prefix_len or 0),
            end_col = capture.stop + (block.prefix_len or 0),
            hl = capture.group,
          })
        end
      end
    end
  end
end

local function build(comment, width)
  local md = require("md-render")
  local fence = require("md-render.fence")
  local lines = vim.split(comment.body:gsub("\r", ""), "\n", { plain = true })
  local doc = { rows = {}, images = {}, width = width, body = comment.body }
  local open
  for i, line in ipairs(lines) do
    local delimiter
    open, delimiter = fence.step(open, line)
    if delimiter and open and open.lang and open.lang:lower() == "mermaid" then
      -- Reserve these fences for text diagrams even when mmdc is installed.
      lines[i] = line:gsub(open.lang, "review_mermaid", 1)
    elseif not open and not delimiter and line:find("%S") then
      -- GitHub comments keep soft line breaks. Express them as Markdown hard breaks.
      lines[i] = image.markdown(line, doc.images, comment.mine and not comment.id) .. "  "
    end
  end
  local builder = md.ContentBuilder.new()
  builder:render_document(lines, {
    max_width = width,
    indent = "",
    text_scale = false,
    expand_state = setmetatable({}, {
      __index = function()
        return true
      end,
    }),
  })
  local content = builder:result()
  local spans, diagrams = {}, {}
  for i = 1, #content.lines do
    spans[i] = {}
  end
  for _, row in ipairs(content.highlights) do
    vim.list_extend(spans[row.line + 1], row.groups)
  end
  for _, link in ipairs(content.link_metadata) do
    if link.url:match("^review%-image:") then
      table.insert(spans[link.line + 1], { col = link.col_start, end_col = link.col_end, hl = "ReviewImage" })
    end
  end
  for _, block in ipairs(content.code_blocks) do
    if block.language == "review_mermaid" then
      table.insert(diagrams, block)
    elseif block.language and block.source_lines then
      code(block, spans)
    end
  end
  for i, text in ipairs(content.lines) do
    doc.rows[i] = chunks(text, spans[i])
  end
  if #doc.rows == 0 then
    doc.rows[1] = {}
  end
  if #diagrams > 0 then
    doc.pending = true
    mermaid.render(diagrams, doc)
  end
  return doc
end

-- A peek can be narrower than the review window and can open while a diagram loads.
local main = setmetatable({}, { __mode = "k" })
local peek = setmetatable({}, { __mode = "k" })
local overview = setmetatable({}, { __mode = "k" })

function M.render(comment, width, view)
  local cache = view and (view.overview and overview or view.peek and peek) or main
  local doc = cache[comment]
  if not doc or doc.body ~= comment.body or (width and doc.width ~= width) then
    local ok, result = pcall(build, comment, width or 80)
    if not ok then
      vim.notify_once("Cannot render review Markdown. " .. tostring(result), vim.log.levels.WARN)
      result = { rows = {}, images = {}, body = comment.body, width = width }
      for line in (comment.body .. "\n"):gmatch("(.-)\n") do
        table.insert(result.rows, { { line, "ReviewComment" } })
      end
    end
    doc = result
    cache[comment] = doc
  end
  if doc.pending and view then
    doc.refresh = view.refresh
  end
  return doc
end

return M
