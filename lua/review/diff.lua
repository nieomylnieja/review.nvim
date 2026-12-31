local api = vim.api
local project = require("review.project")
local syntax = require("review.syntax")
local ns = api.nvim_create_namespace("review.diff")
local M = {}

-- Match lines within a replacement without moving the red rows out of their original hunk.
function M.match_lines(old, lines, first, removed, start, added)
  local matches = {}
  if removed == 0 or added == 0 or removed + added > 512 then
    return matches
  end
  if removed == 1 and added == 1 then
    return { [first] = start }
  end
  local a = table.concat(old, "\n", first, first + removed - 1) .. "\n"
  local b = table.concat(lines, "\n", start, start + added - 1) .. "\n"
  if #a + #b > 32768 then
    return matches
  end
  -- Similarity matching gets expensive on wide lines. For larger blocks, only pair equal runs.
  local opts = { result_type = "indices", linematch = #a + #b <= 4096 and 60 or false }
  for _, pair in ipairs(vim.text.diff(a, b, opts)) do
    local left, deleted, right, inserted = unpack(pair)
    if deleted == inserted then
      for i = 0, deleted - 1 do
        matches[first + left - 1 + i] = start + right - 1 + i
      end
    end
  end
  return matches
end

-- Use the same token boundaries in source and overview buffers, regardless of 'iskeyword'.
-- Keep decimal numbers and identifiers together. Match punctuation one character at a time.
local token_pattern = [[\d\+\.\d\+\|\%(\w\|[^\x00-\x7f]\)\+\|\S]]

local function tokenize(line)
  local tokens = vim.fn.matchstrlist({ line }, token_pattern)
  local values, words = {}, 0
  for i, token in ipairs(tokens) do
    values[i] = token.text
    token.word = token.text:match("^[%w_\128-\255]") ~= nil
    if token.word then
      words = words + 1
    end
  end
  return { tokens = tokens, text = table.concat(values, "\n") .. "\n", words = words }
end

local function should_highlight(left, right, edits)
  -- Four or more separate edits are hard to follow, even with a shared prefix.
  if #edits > 3 then
    return false
  end
  -- Count only words and numbers. Unrelated calls often share all their punctuation.
  local shared = left.words
  for _, edit in ipairs(edits) do
    for i = edit[1], edit[1] + edit[2] - 1 do
      if left.tokens[i].word then
        shared = shared - 1
      end
    end
  end
  -- In "returnURL string" and "returnURL url.URL", the matching pair accounts for 40% of the words.
  return shared * 2 >= 0.4 * (left.words + right.words)
end

local function bounds(tokens, first, count)
  local last = tokens[first + count - 1]
  return tokens[first].byteidx, last.byteidx + #last.text
end

function M.spans(old, new)
  local backgrounds = { [0] = "ReviewDiffDelete" }
  local additions = {}
  if not new or new == "" or old == "" or #old + #new > 4096 then
    return backgrounds, additions
  end

  -- One token per line gives a single span for adjacent edits, including spaces between them.
  local left, right = tokenize(old), tokenize(new)
  if left.words == 0 or right.words == 0 then
    return backgrounds, additions
  end
  local edits = vim.text.diff(left.text, right.text, { result_type = "indices", algorithm = "minimal" })
  if not should_highlight(left, right, edits) then
    return backgrounds, additions
  end
  for _, change in ipairs(edits) do
    local first, removed, start, added = unpack(change)
    if removed > 0 then
      local from, to = bounds(left.tokens, first, removed)
      backgrounds[from] = "ReviewDiffDeleteText"
      backgrounds[to] = "ReviewDiffDelete"
    end
    if added > 0 then
      table.insert(additions, { bounds(right.tokens, start, added) })
    end
  end
  return backgrounds, additions
end

local function deleted_line(buf, old, lines, row, edges)
  local backgrounds, additions = M.spans(old, lines[row])
  for _, span in ipairs(additions) do
    api.nvim_buf_set_extmark(buf, ns, row - 1, span[1], {
      end_col = span[2],
      hl_group = "ReviewDiffAddText",
      priority = 15,
    })
  end
  return syntax.chunks(old, backgrounds, edges)
end

-- Virtual lines drawn from the gutter count its cells when expanding tabs.
-- Expand from source column zero, including tabs between highlighted spans.
function M.expand_tabs(chunks, tabstop)
  local col = 0
  for _, chunk in ipairs(chunks) do
    local text, start = chunk[1], 1
    chunk[1] = text:gsub("()\t", function(at)
      col = col + api.nvim_strwidth(text:sub(start, at - 1))
      local spaces = tabstop - col % tabstop
      col, start = col + spaces, at + 1
      return (" "):rep(spaces)
    end)
    col = col + api.nvim_strwidth(text:sub(start))
  end
end

-- Native virtual-line wrapping starts in the number column with virt_lines_leftcol.
-- Leave that column blank on continuations, without splitting the reader's text.
local function display_rows(hunk, rows)
  local visible, starts, lines = {}, {}, {}
  local width, gutter = hunk.width, hunk.gutter
  for i, chunks in ipairs(rows) do
    starts[i] = #visible + 1
    local row, used = {}, 0
    local function continuation()
      row[#row + 1] = chunks[#chunks]
      visible[#visible + 1], lines[#lines + 1] = row, i
      row, used = { { (" "):rep(gutter), "ReviewDiffDeleteNr" } }, gutter
    end
    for _, chunk in ipairs(chunks) do
      local text, group = chunk[1], chunk[2]
      local cells = api.nvim_strwidth(text)
      if not width or used + cells <= width then
        row[#row + 1] = chunk
        used = used + cells
      else
        -- Only split tokens that cross the right edge. Keep combining marks
        -- with their base character and count wide characters in screen cells.
        local first, byte = 1, 1
        for _, char in ipairs(vim.fn.split(text, [[\zs]])) do
          local size = api.nvim_strwidth(char)
          if used + size > width then
            if first < byte then
              row[#row + 1] = { text:sub(first, byte - 1), group }
            end
            continuation()
            first = byte
          end
          used, byte = used + size, byte + #char
        end
        row[#row + 1] = { text:sub(first), group }
      end
    end
    visible[#visible + 1], lines[#lines + 1] = row, i
  end
  starts[#rows + 1] = #visible + 1
  hunk.starts, hunk.lines_at = starts, lines
  return visible
end

function M.display(buf, hunk, rows)
  hunk.rows = rows
  hunk.mark = api.nvim_buf_set_extmark(buf, ns, hunk.row, 0, {
    id = hunk.mark,
    virt_lines = display_rows(hunk, rows),
    virt_lines_leftcol = true,
    virt_lines_above = hunk.row == hunk.gap,
  })
end

local function paint(buf, state, gutter, tabstop)
  state.blocks, state.by_old = {}, {}
  local before = state.before
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local current = table.concat(lines, "\n")
  if current:find("\0", 1, true) then
    return
  end
  if (#lines > 1 or current ~= "") and vim.bo[buf].endofline then
    current = current .. "\n"
  end
  local hunks = vim.text.diff(before, current, { result_type = "indices", algorithm = "histogram" })
  -- Unpaired deletions can move without changing any of their text or colors.
  local cached = state.deleted
  state.deleted = {}
  local old
  for _, hunk in ipairs(hunks) do
    local first, removed, start, added = unpack(hunk)
    -- For pure deletions the diff gives the number of surviving lines before the gap.
    local row = added == 0 and start or start - 1
    if removed > 0 then
      old = old or vim.split(before, "\n", { plain = true })
      local matches = M.match_lines(old, lines, first, removed, start, added)
      local highlights = syntax.rows(state, old, first, removed)
      local deleted = {}
      local block = {
        gap = row,
        row = math.min(row, #lines - 1),
        first = first,
        lines = deleted,
        gutter = gutter,
        width = state.width,
      }
      state.blocks[row] = block
      for i = first, first + removed - 1 do
        state.by_old[i] = block
        local chunks = not matches[i] and cached and cached[i]
        if not chunks then
          chunks = deleted_line(buf, old[i], lines, matches[i], highlights[i])
          if old[i]:find("\t", 1, true) then
            M.expand_tabs(chunks, tabstop)
          end
          local number = tostring(i) .. " "
          table.insert(chunks, 1, { (" "):rep(gutter - #number) .. number, "ReviewDiffDeleteNr" })
        end
        if not matches[i] then
          state.deleted[i] = chunks
        end
        table.insert(deleted, chunks)
      end
      M.display(buf, block, deleted)
    end
    if added > 0 then
      api.nvim_buf_set_extmark(buf, ns, row, 0, {
        end_row = row + added,
        end_col = 0,
        hl_group = "ReviewDiffAdd",
        hl_eol = true,
        priority = 10,
      })
    end
  end
end

local function restore_width(state, win)
  if state.original_width and vim.wo[win].numberwidth == state.required then
    vim.wo[win][0].numberwidth = state.original_width
  end
end

local function clear_buffer(buf, state)
  if state.leave then
    pcall(api.nvim_del_autocmd, state.leave)
  end
  if state.original_width then
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      restore_width(state, win)
    end
    state.original_width = nil
  end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
end

-- A large deletion can leave fewer gutter cells than the old line number needs.
local function gutter_width(s, buf, state, win)
  if win == -1 then
    return 0
  end
  local width = vim.fn.getwininfo(win)[1].textoff
  if width < state.required and vim.wo[win].number then
    if not state.original_width then
      state.original_width = vim.wo[win].numberwidth
      state.leave = api.nvim_create_autocmd("BufLeave", {
        group = s.group,
        buffer = buf,
        callback = function()
          restore_width(state, api.nvim_get_current_win())
        end,
      })
    end
    vim.wo[win][0].numberwidth = state.required
    width = vim.fn.getwininfo(win)[1].textoff
  end
  return width
end

function M.draw(s, buf, path)
  local state = s.diffs[buf]
  if state and state.path ~= path then
    clear_buffer(buf, state)
    s.diffs[buf], state = nil, nil
  end
  if not s.files[path] or s.files[path] == "D" or vim.bo[buf].binary then
    return
  end
  if not state then
    local before, err = project.before(s, path)
    if err then
      vim.notify("Cannot compare " .. path .. ". " .. err, vim.log.levels.WARN)
    end
    state = { path = path, before = before and not before:find("\0", 1, true) and before:gsub("\r\n", "\n") }
    if state.before then
      local count = vim.fn.count(state.before, "\n") + (vim.endswith(state.before, "\n") and 0 or 1)
      state.required = #tostring(count) + 1
    end
    s.diffs[buf] = state
  end
  if not state.before then
    return
  end
  local tick, tabstop = api.nvim_buf_get_changedtick(buf), vim.bo[buf].tabstop
  local win = s.reader and s.reader.source == buf and s.reader.source_win or vim.fn.bufwinid(buf)
  if win ~= -1 and (not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf) then
    win = vim.fn.bufwinid(buf)
  end
  local gutter = gutter_width(s, buf, state, win)
  local width = win ~= -1 and vim.wo[win].wrap and api.nvim_win_get_width(win)
  if width and width <= gutter + 1 then
    width = false
  end
  local lang = vim.treesitter.language.get_lang(vim.bo[buf].filetype)
  if lang ~= state.lang or gutter ~= state.gutter or tabstop ~= state.tabstop then
    state.deleted, state.tick = nil, nil
  end
  if lang ~= state.lang then
    state.lang, state.parser, state.syntax = lang, nil, {}
  end
  if tick ~= state.tick then
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    state.width = width
    paint(buf, state, gutter, tabstop)
    state.tick, state.gutter, state.tabstop = tick, gutter, tabstop
  elseif width ~= state.width then
    state.width = width
    for _, block in pairs(state.blocks) do
      block.width = width
      M.display(buf, block, block.rows)
    end
  end
  return state
end

function M.clear(s)
  for buf, state in pairs(s.diffs or {}) do
    if api.nvim_buf_is_loaded(buf) then
      clear_buffer(buf, state)
    end
  end
end

return M
