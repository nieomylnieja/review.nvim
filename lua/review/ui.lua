local api = vim.api
local diff = require("review.diff")
local github = require("review.github")
local image = require("review.image")
local markdown = require("review.markdown")
local navigation = require("review.navigation")
local signs = require("review.signs")
local store = require("review.store")
local time = require("review.time")
local M = {}
local ns = api.nvim_create_namespace("review.threads")
local draft_ns = api.nvim_create_namespace("review.draft")

function M.path(s, buf)
  if s.deleted_buf and s.deleted_buf == (buf == 0 and api.nvim_get_current_buf() or buf) then
    return s.deleted_path
  end
  if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  local path = api.nvim_buf_get_name(buf)
  if vim.startswith(path, s.root .. "/") then
    return path:sub(#s.root + 2)
  end
end

local function attribution(comment)
  local age = time.ago(comment.created_at)
  return "@" .. comment.author, age ~= "" and " " .. age or ""
end

-- Review lines are inclusive and one-based. Neovim excludes the end of a highlight.
function M.highlight(buf, first, last)
  return api.nvim_buf_set_extmark(buf, ns, first - 1, 0, {
    end_row = last,
    end_col = 0,
    hl_group = "ReviewRange",
    hl_eol = true,
    priority = 25,
  })
end

function M.open_comment(buf, config)
  local source = api.nvim_get_current_buf()
  local source_win = api.nvim_get_current_win()
  vim.b[buf].review_source_win = source_win
  -- A global statusline follows the focused window. Otherwise the source keeps its own.
  local global = vim.o.laststatus == 3
  local lualine = package.loaded.lualine
  if lualine and global then
    local function refresh()
      lualine.refresh({ scope = "window", place = { "statusline" }, force = true })
    end
    -- Entering from below moves the file cursor before Lualine's next refresh.
    refresh()
    api.nvim_create_autocmd("ModeChanged", { buffer = buf, callback = refresh })
  end
  local win = api.nvim_open_win(buf, true, config)
  -- Any local value outside global mode would draw a statusline over the line below the float.
  local statusline = global and vim.wo[source_win].statusline or ""
  api.nvim_set_option_value("statusline", statusline, { scope = "local", win = win })
  -- The source cursor stops moving while the comment has focus.
  local illuminate = package.loaded["illuminate.highlight"]
  if illuminate then
    illuminate.buf_clear_references(source)
  end
  return win
end

local function position(t)
  if t.side == "LEFT" then
    return t.line
  end
  if t.buf and api.nvim_buf_is_loaded(t.buf) then
    local pos = api.nvim_buf_get_extmark_by_id(t.buf, ns, t.mark, {})
    if pos[1] then
      t.line = pos[1] + 1
    end
    if t.range then
      local first = api.nvim_buf_get_extmark_by_id(t.buf, ns, t.range, {})[1]
      if first then
        t.start_line = math.min(first + 1, t.line)
      end
    end
  end
  return t.line
end

local function fit(text, width)
  local length = math.max(1, width)
  local part = vim.fn.strcharpart(text, 0, length)
  while length > 1 and vim.fn.strdisplaywidth(part) > width do
    length = length - 1
    part = vim.fn.strcharpart(part, 0, length)
  end
  return part
end

local function clip(text, width)
  if width < 1 then
    return ""
  end
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  local part = fit(text, width - 1)
  return (vim.fn.strdisplaywidth(part) < width and vim.trim(part) or "") .. "…"
end

local function plain(chunks)
  return table.concat(vim.tbl_map(function(chunk)
    return chunk[1]
  end, chunks))
end

local function preview(lines)
  local parts = {}
  for _, line in ipairs(lines) do
    local text = plain(line)
    local group = line[1] and line[1][2]
    if group == "ReviewImage" or group == "ReviewDiagram" then
      if #parts == 0 then
        return group == "ReviewImage" and text or "Mermaid diagram", group
      end
      break
    end
    if text:find("%S") then
      table.insert(parts, vim.trim(text))
    end
  end
  return table.concat(parts, " "), "Comment"
end

local reply_prefix = "↳ "

local function reply_offset(thread, comment)
  return thread and comment ~= thread.comments[1] and vim.fn.strdisplaywidth(reply_prefix) or 0
end

local function header(view, t, c, lines)
  local chunks = { { view.indent, "Normal" } }
  local room = view.width
  local function add(text, group)
    local width = vim.fn.strdisplaywidth(text)
    if text ~= "" and width <= room then
      table.insert(chunks, { text, group })
      room = room - width
    end
  end
  local root = t and c == t.comments[1]
  local folded = root and t.folded
  if not root then
    add(reply_prefix, "ReviewDivider")
  elseif folded then
    add("▸ ", "ReviewFold")
  end
  local author, age = attribution(c)
  local status = c.unsynced and "  ◇ local"
    or c.pending and "  ◇ pending"
    or root and t.state ~= "unresolved" and "  " .. t.state
    or ""
  -- Leave space for a readable preview in a narrow split.
  local reserve = folded and math.min(14, math.floor(room / 2)) or 0
  room = room - reserve
  add(clip(author, room), "ReviewAuthor")
  if vim.fn.strdisplaywidth(age .. status) <= room then
    add(age, "ReviewTime")
  end
  add(status, c.pending and "ReviewPending" or "ReviewOpen")
  if folded and #t.comments > 1 then
    local replies = #t.comments - 1
    add(("  %d %s"):format(replies, replies == 1 and "reply" or "replies"), "ReviewOpen")
  end
  if root and view.span then
    add("  " .. view.span, "ReviewTime")
  end
  if folded then
    room = room + reserve
    local text, group = preview(lines)
    add("  " .. clip(text, room - 2), group)
  elseif not root and room >= 2 then
    add(" " .. ("─"):rep(room - 1), "ReviewDivider")
  elseif root and view.badge then
    add(view.badge, "Comment")
  end
  return chunks
end

local function body_line(view, chunks, offset)
  local body = plain(chunks)
  local indent = view.indent .. (" "):rep(offset)
  local width = math.max(1, view.width - offset)
  local index, byte = 1, 1
  repeat
    local part = fit(body, width)
    if #part < #body then
      part = part:match("^(.+%s)") or part
    end
    local row = { { indent, "Normal" } }
    local remaining = #part
    while remaining > 0 do
      local text, color = unpack(chunks[index])
      local piece = text:sub(byte, byte + remaining - 1)
      table.insert(row, { piece, color })
      remaining = remaining - #piece
      byte = byte + #piece
      if byte > #text then
        index, byte = index + 1, 1
      end
    end
    table.insert(view.rows, row)
    body = body:sub(#part + 1)
  until body == ""
end

local function divider(view)
  local rule = ("─"):rep(view.width)
  return { { view.indent, "Normal" }, { rule, "ReviewDivider" } }
end

local function track(buf, t)
  local anchor = position(t)
  if t.unavailable or #t.comments == 0 or anchor > api.nvim_buf_line_count(buf) then
    return
  end
  local span
  if t.start_line and t.start_line < anchor then
    -- Keep tracking the first line when the reader and its highlight are gone.
    t.range = api.nvim_buf_set_extmark(buf, ns, t.start_line - 1, 0, { id = t.buf == buf and t.range or nil })
    span = ("L%d–L%d"):format(t.start_line, anchor)
  elseif t.range and t.buf == buf then
    api.nvim_buf_del_extmark(buf, ns, t.range)
    t.range, t.start_line = nil, nil
  end
  -- Keep separate moving anchors even when several threads share a sign.
  t.mark = api.nvim_buf_set_extmark(buf, ns, anchor - 1, 0, { id = t.buf == buf and t.mark or nil })
  t.buf = buf
  return anchor, span
end

local function append(view, t)
  for index, c in ipairs(t.comments) do
    local first = #view.rows + 1
    if index == 1 and #view.rows > 0 then
      table.insert(view.rows, divider(view))
    end
    local offset = reply_offset(t, c)
    local lines = markdown.render(c, math.max(1, view.width - offset), view).rows
    table.insert(view.rows, header(view, t, c, lines))
    -- The header and body share a target. Edit only the body when the thread is open.
    local target = { thread = t, comment = c, header = #view.rows, row = #view.rows }
    if not t.folded then
      target.row = target.row + 1
      for _, line in ipairs(lines) do
        body_line(view, line, offset)
      end
    end
    target.height = #view.rows - target.row + 1
    for row = first, #view.rows do
      view.targets[row] = target
    end
    if t.folded then
      break
    end
  end
end

local function render(s, buf, t, groups, width, anchor, span, original)
  local view = groups[anchor]
  if not view then
    local source = original or api.nvim_buf_get_lines(buf, anchor - 1, anchor, false)[1]
    local indent = source:match("^%s*")
    view = {
      rows = {},
      owners = {},
      targets = {},
      indent = indent,
      width = math.max(1, width - vim.fn.strdisplaywidth(indent)),
      refresh = function()
        if s.stopped or not api.nvim_buf_is_loaded(buf) or (s.gap and s.gap.buf == buf) then
          return
        end
        M.draw(s, buf)
        if s.reader and s.reader.source == buf then
          s.reader.refresh()
        end
        -- A finished diagram can make this discussion taller than it was at the first reveal.
        local shown = s.revealed
        if shown and shown.thread.buf == buf and position(shown.thread) == anchor then
          M.reveal(s, shown.thread, shown.win, shown.line)
        end
      end,
    }
    groups[anchor] = view
  end
  view.span = span
  view.badge = s.demo and not t.personal and "  · sample" or nil
  if t.folded == nil then
    t.folded = s.folds[t.state] == "closed"
  end
  append(view, t)
  t.last_row = #view.rows
  local border = signs.group(t)
  for i = #view.owners + 1, #view.rows do
    view.owners[i] = t.mark
    view.rows[i].border = border
  end
end

local function reserve_rows(rows, gap)
  for _ = 1, gap.height do
    table.insert(rows, gap.after + 1, { { "" } })
  end
  return rows
end

local function displayed_rows(view, gap, buf)
  if not gap or gap.buf ~= buf or gap.mark ~= view.owners[1] or gap.after > #view.rows then
    return view.rows
  end
  local rows = reserve_rows(vim.list_slice(view.rows), gap)
  if not gap.editing then
    local separator = gap.reply and header(view, nil, { author = "you", pending = true }) or divider(view)
    table.insert(rows, gap.after > 0 and gap.after + 1 or gap.height + 1, separator)
  end
  return rows
end

-- Draw the rule in the number column, outside the text the reader can yank.
local function block(rows, offset)
  local gutter = offset >= 2 and (" "):rep(offset - 2) .. "│ " or (" "):rep(offset)
  local lines = {}
  for i, chunks in ipairs(rows) do
    -- Only the temporary rows of a new draft have no saved thread.
    local line = { { gutter, chunks.border or "ReviewPending" } }
    -- Virtual lines starting in the gutter have different tab stops from the source.
    table.insert(line, { (" "):rep(vim.fn.strdisplaywidth(chunks[1][1])), "ReviewBlock" })
    for j = 2, #chunks do
      local chunk = chunks[j]
      table.insert(line, { chunk[1], { "ReviewBlock", chunk[2] } })
    end
    -- An empty final chunk extends the background to the edge of the window.
    table.insert(line, { "", "ReviewBlock" })
    lines[i] = line
  end
  return lines
end

-- The overview owns its display rows. Leave the live buffer's moving marks
-- and the row offsets used by its draft editor untouched.
function M.discussions(s, items, indent, width, offset, refresh)
  local view = {
    overview = true,
    rows = {},
    targets = {},
    indent = indent,
    width = math.max(1, width - #indent),
    refresh = refresh,
  }
  for _, item in ipairs(items) do
    local t = item.thread
    if t.folded == nil then
      t.folded = s.folds[t.state] == "closed"
    end
    view.span = item.first and ("L%d–L%d"):format(item.first, item.line)
    view.badge = s.demo and not t.personal and "  · sample" or nil
    local first = #view.rows + 1
    append(view, t)
    local group = signs.group(t)
    for i = first, #view.rows do
      view.rows[i].border = group
    end
  end
  return block(view.rows, offset), view.targets
end

-- Original line numbers belong to the base revision. Only the gap where a
-- deletion is displayed moves when the local buffer changes.
local function deleted_threads(s, buf, state, width, gutter)
  local groups, badges, annotated = {}, {}, {}
  for index, t in ipairs(s.threads) do
    if t.path == state.path and t.side == "LEFT" and not t.unavailable then
      local hunk = state.by_old[t.line]
      t.buf = nil
      if hunk then
        annotated[hunk] = true
        local first = t.start_line or t.line
        badges[first] = signs.group(t, badges[first])
        -- Negative IDs cannot collide with moving source extmarks.
        t.buf, t.mark = buf, -index
        local span = t.start_line and ("L%d–L%d"):format(t.start_line, t.line)
        local text = plain(hunk.lines[t.line - hunk.first + 1]):sub(gutter + 1)
        render(s, buf, t, groups, width, t.line, span, text)
      end
    end
  end
  local gap = s.gap and s.gap.buf == buf and s.gap
  if gap and gap.old and state.by_old[gap.old] then
    annotated[state.by_old[gap.old]] = true
  end
  for _, hunk in pairs(state.blocks) do
    if hunk.targets and not annotated[hunk] then
      hunk.targets = nil
      diff.display(buf, hunk, hunk.lines)
    end
  end
  for hunk in pairs(annotated) do
    local rows, targets = {}, {}
    for i, chunks in ipairs(hunk.lines) do
      local line = hunk.first + i - 1
      local view = groups[line]
      local draft = gap and gap.old == line and gap
      local number = chunks[1][1]
      if badges[line] and number:sub(1, 2) == "  " then
        chunks = vim.list_slice(chunks)
        chunks[1] = { number:sub(3), "ReviewDiffDeleteNr" }
        table.insert(chunks, 1, { " ", badges[line] })
      end
      table.insert(rows, chunks)
      local base = #rows
      targets[base] = { old = line, base = base }
      if view or draft then
        local comments = view and displayed_rows(view, draft, buf) or reserve_rows({}, draft)
        for j, row in ipairs(block(comments, gutter)) do
          table.insert(rows, row)
          local target = view and view.targets[j]
          if target then
            target.old, target.base = line, base
            targets[#rows] = target
          end
        end
      end
    end
    hunk.targets = targets
    diff.display(buf, hunk, rows)
  end
end

function M.draw(s, buf)
  local path = M.path(s, buf)
  if path then
    local map_line
    local groups = {}
    local win = vim.fn.getwininfo(vim.fn.bufwinid(buf))[1]
    local width = win and math.max(10, win.width - win.textoff - 1) or 80
    for _, t in ipairs(s.threads) do
      if t.path == path and (t.side == "LEFT") == (buf == s.deleted_buf) then
        if t.reviewed and t.side ~= "LEFT" and not t.unavailable and t.buf ~= buf then
          map_line = map_line or require("review.project").line_map(s, buf, path)
          local mapped = map_line(t.reviewed)
          t.line, t.unavailable = mapped or t.reviewed, mapped == nil
          t.start_line = t.reviewed_start and map_line(t.reviewed_start)
        end
        local anchor, span = track(buf, t)
        if anchor and not s.passive then
          render(s, buf, t, groups, width, anchor, span)
        end
      end
    end
    s.views[buf] = {}
    for line, view in pairs(groups) do
      local id = view.owners[1]
      api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
        id = id,
        virt_lines_leftcol = true,
        virt_lines = block(displayed_rows(view, s.gap, buf), win and win.textoff or 0),
      })
      s.views[buf][id] = view
    end
    signs.draw(s, buf, position)
    local state = not s.passive and diff.draw(s, buf, path)
    local removed = state and next(state.blocks)
    if removed then
      deleted_threads(s, buf, state, width, state.gutter)
    end
    if next(groups) or removed then
      navigation.bind(s, buf, M)
    end
  elseif not s.passive and s.diffs[buf] then
    diff.draw(s, buf, nil)
  end
end

function M.thread_range(t)
  local last = position(t)
  return t.start_line or last, last
end

-- Scroll the window until the discussion of the thread fits below the cursor.
-- The cursor stays on its line and keeps its scroll margin, so a discussion
-- that is taller than the remaining rows stays cut off at the bottom.
-- Pass the line of an earlier reveal to repeat it only while the cursor is still there.
function M.reveal(s, thread, win, line)
  win = win or api.nvim_get_current_win()
  s.revealed = nil
  if
    s.passive
    or thread.side == "LEFT"
    or thread.unavailable
    or not thread.last_row
    or not api.nvim_win_is_valid(win)
    or not vim.tbl_contains(s.threads, thread)
  then
    return
  end
  local buf, cursor = api.nvim_win_get_buf(win), api.nvim_win_get_cursor(win)[1]
  local anchor = thread.buf == buf and position(thread)
  -- An open reader has its own position in the window.
  if not anchor or cursor > anchor or (line and line ~= cursor) or (s.reader and s.reader.source == buf) then
    return
  end
  s.revealed = { thread = thread, win = win, line = cursor }
  api.nvim_win_call(win, function()
    local height = vim.fn.getwininfo(win)[1].height
    local margin = math.min(vim.wo[win].scrolloff, math.floor((height - 1) / 2))
    -- Neovim counts the discussion as filler of the next line, so add its rows.
    -- The column selects the cursor row of a wrapped line. Without 'wrap' the line
    -- has one row, but a column past the window width would still skip that row.
    local rows = api.nvim_win_text_height(win, {
      start_row = cursor - 1,
      start_vcol = vim.wo[win].wrap and vim.fn.virtcol(".") - 1 or 0,
      end_row = anchor - 1,
    }).all + thread.last_row
    for _ = 1, height do
      local above = vim.fn.winline() - 1
      local top = vim.fn.winsaveview()
      -- Ctrl-E removes one filler row, or one whole wrapped line without 'smoothscroll'.
      local step = (top.topfill > 0 or vim.wo[win].smoothscroll) and 1
        or api.nvim_win_text_height(win, {
          start_row = top.topline - 1,
          start_vcol = 0,
          end_row = top.topline - 1,
        }).all
      if above + rows <= height or above - step < margin then
        break
      end
      vim.cmd.normal({ args = { vim.keycode("<C-e>") }, bang = true })
    end
  end)
end

function M.peek(s, selected)
  local source = api.nvim_get_current_win()
  local buf, line = api.nvim_get_current_buf(), vim.fn.line(".")
  local width = math.min(80, math.max(1, api.nvim_win_get_width(0) - 4))
  local view = { indent = "", width = width, peek = true }
  local preview, win
  local function height()
    return math.min(#view.rows, math.max(1, math.floor(vim.o.lines / 2)))
  end
  function view.refresh()
    if s.stopped or (win and not api.nvim_win_is_valid(win)) then
      return
    end
    view.rows, view.targets = {}, {}
    for _, t in ipairs(selected and { selected } or s.threads) do
      if selected or signs.visible(s, buf, t) then
        local first, last = M.thread_range(t)
        if selected or first == line then
          view.span = t.start_line and ("L%d–L%d"):format(first, last) or nil
          append(view, vim.tbl_extend("force", t, { folded = false }))
        end
      end
    end
    if win and api.nvim_win_get_buf(win) == preview then
      navigation.write(preview, view.rows)
      api.nvim_win_set_height(win, height())
    end
  end
  view.refresh()
  if #view.rows == 0 then
    return
  end
  preview = api.nvim_create_buf(false, true)
  vim.bo[preview].bufhidden = "wipe"
  navigation.write(preview, view.rows)
  win = M.open_comment(preview, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height(),
    style = "minimal",
    border = "rounded",
    title = " Review ",
  })
  vim.wo[win].wrap = false
  local function close()
    if api.nvim_win_is_valid(win) then
      api.nvim_win_close(win, true)
    end
  end
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, close, { buffer = preview, nowait = true })
  end
  navigation.buffer_keys(preview, source, close)
  if s.passive then
    vim.keymap.set("n", "<leader>gu", function()
      close()
      require("review").refresh()
    end, { buffer = preview, desc = "Refresh review comments" })
  end
  api.nvim_create_autocmd("WinLeave", { buffer = preview, once = true, callback = vim.schedule_wrap(close) })
  return true
end

function M.clear(s)
  navigation.close(s)
  signs.clear(s)
  for buf in pairs(s.buffers) do
    if api.nvim_buf_is_loaded(buf) then
      api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end
end

local function at_cursor(s, old)
  local path, n = M.path(s, 0), old or vim.fn.line(".")
  local left = old ~= nil or api.nvim_get_current_buf() == s.deleted_buf
  local list = {}
  for _, t in ipairs(s.threads) do
    if not t.unavailable and t.path == path and (t.side == "LEFT") == left and position(t) == n then
      table.insert(list, t)
    end
  end
  return list
end

-- A comment is one fold level. Recursive commands include sibling threads on the line.
function M.fold(s, key, mark, old)
  key = key or "za"
  local buf = api.nvim_get_current_buf()
  local all = key:match("^z[mMrR]$")
  local targets = {}
  for _, t in ipairs(all and s.threads or at_cursor(s, old)) do
    if
      t.buf == buf
      and not t.unavailable
      and (not mark or t.mark == mark or key:match("^z[ACO]$") or all)
    then
      table.insert(targets, t)
    end
  end
  if #targets == 0 then
    return false
  end
  local close = key:match("^z[cCmM]$") ~= nil
  if key == "za" or key == "zA" then
    close = vim.iter(targets):any(function(t)
      return not t.folded
    end)
  end
  for _, t in ipairs(targets) do
    t.folded = close
  end
  M.draw(s, buf)
  return true
end

function M.preview(s, external, old, selected)
  local images = {}
  for _, t in ipairs(selected and { selected } or at_cursor(s, old)) do
    for _, c in ipairs(t.comments) do
      vim.list_extend(images, markdown.render(c).images)
    end
  end
  if #images == 0 then
    vim.notify("No review image on this line")
  elseif #images == 1 then
    image.open(images[1], external)
  else
    vim.ui.select(images, {
      prompt = "Review image",
      format_item = function(item)
        return item.name
      end,
    }, function(item)
      if item then
        image.open(item, external)
      end
    end)
  end
end

function M.threads_changed()
  api.nvim_exec_autocmds("User", { pattern = "ReviewThreadsChanged" })
end

function M.selection(s)
  local region = vim.fn.getregionpos(vim.fn.getpos("v"), vim.fn.getpos("."), { type = vim.fn.mode() })
  vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
  if #region > 0 then
    local first, last = region[1][1][2], region[#region][2][2]
    if vim.fn.line(".") ~= last then
      api.nvim_win_set_cursor(0, { last, 0 })
    end
    M.comment(s, first)
  end
end

local function refresh(s, buf, thread)
  M.threads_changed()
  if s.overview and buf == s.overview.buf then
    buf = thread.buf
      or (thread.path == s.deleted_path and s.deleted_buf)
      or vim.fn.bufnr(s.root .. "/" .. thread.path)
    if not s.buffers[buf] then
      return
    end
  end
  if not api.nvim_buf_is_loaded(buf) then
    return
  end
  if #thread.comments == 0 and thread.mark and (thread.side ~= "LEFT" or buf == s.deleted_buf) then
    api.nvim_buf_del_extmark(buf, ns, thread.mark)
    if thread.range then
      api.nvim_buf_del_extmark(buf, ns, thread.range)
    end
  end
  M.draw(s, buf)
  if s.reader and s.reader.source == buf then
    if #thread.comments == 0 then
      navigation.close(s)
    else
      s.reader.refresh()
    end
  end
end

function M.resolve(s, thread)
  if s.syncing or s.refreshing or s.draft then
    return vim.notify("Finish the current review operation first", vim.log.levels.WARN)
  end
  local buf = api.nvim_get_current_buf()
  if not thread then
    local choices = at_cursor(s)
    if #choices ~= 1 then
      return vim.notify("Move into the discussion to select a GitHub thread")
    end
    thread = choices[1]
  end
  if not thread.key or thread.personal then
    return vim.notify("This thread is local")
  end
  github.resolve(s, thread, function()
    refresh(s, buf, thread)
  end)
end

function M.discard_detached(s, thread)
  vim.ui.select(
    { "Cancel", "Discard" },
    { prompt = "Discard this local draft?", kind = "review_comment" },
    function(choice)
      if
        choice ~= "Discard"
        or s.stopped
        or not thread.detached
        or not vim.tbl_contains(s.threads, thread)
      then
        return
      end
      if s.syncing or s.refreshing or s.draft then
        return vim.notify("Finish the current review operation first", vim.log.levels.WARN)
      end
      local ok, err = pcall(store.save, s, thread, thread.comments[1], nil, position)
      if not ok then
        return vim.notify(err, vim.log.levels.WARN)
      end
      M.threads_changed()
    end
  )
end

function M.delete(s, target)
  local buf = api.nvim_get_current_buf()
  local thread, comment = target.thread, target.comment
  if s.syncing or s.refreshing then
    return vim.notify("Wait for the GitHub review operation to finish", vim.log.levels.WARN)
  end
  if
    (thread.buf ~= buf and not (s.overview and buf == s.overview.buf))
    or not comment.mine
    or not comment.pending
  then
    return
  end
  if not vim.tbl_contains(thread.drafts, comment) then
    if s.pr and comment.id and thread.key then
      if thread.comments[1] == comment and #thread.comments > 1 then
        return vim.notify("This comment has replies. Delete pending replies first.", vim.log.levels.WARN)
      end
      github.delete(s, thread, comment, function()
        refresh(s, buf, thread)
      end)
    end
    return
  end
  store.save(s, thread, comment, nil, position)
  refresh(s, buf, thread)
end

-- Keep review edits out of source undo history, formatters and LSP didChange.
-- The draft has its own :write, anchored to a moving source line.
function M.comment(s, first, target, editing, old, overview)
  if s.syncing or s.refreshing then
    return vim.notify("Wait for the GitHub review operation to finish", vim.log.levels.WARN)
  end
  if s.draft and api.nvim_buf_is_valid(s.draft) then
    local open = vim.fn.win_findbuf(s.draft)[1]
    if open and api.nvim_win_get_config(open).hide then
      vim.notify("Return to the file with the unfinished review draft")
    elseif open then
      api.nvim_set_current_win(open)
    end
    return
  end
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local path = overview and overview.path or M.path(s, buf)
  local n = overview and overview.row or old and old.line or vim.fn.line(".")
  local left = old or buf == s.deleted_buf or overview and overview.side == "LEFT"
  if not path then
    return
  end
  local thread = target and target.thread
  local existing = editing and target.comment or nil
  if s.pr and thread and thread.personal and existing ~= thread.comments[1] then
    return vim.notify("Sync the first local comment before replying", vim.log.levels.WARN)
  end
  if thread and not overview and (thread.buf ~= buf or position(thread) ~= n) then
    return
  end
  first = first or (not overview and thread and thread.start_line) or n
  -- A collapsed overview thread has no visible body to cover.
  editing = editing and not (overview and thread.folded)
  local initial = existing and existing.body or ""
  local lines = vim.split(initial, "\n", { plain = true })
  local draft = api.nvim_create_buf(false, true)
  local anchor
  if not old then
    anchor = first < n and M.highlight(buf, first, n) or api.nvim_buf_set_extmark(buf, ns, n - 1, 0, {})
  end
  s.draft = draft
  local b = vim.bo[draft]
  b.buftype, b.bufhidden, b.swapfile = "acwrite", "wipe", false
  b.comments, b.formatoptions = "", ""
  b.autoindent, b.smartindent = false, false
  -- Statusline plugins look for the Git branch in the directory of the current buffer.
  -- Neovim does not shorten this name for display, so pass it relative to the working directory.
  api.nvim_buf_set_name(draft, vim.fn.fnamemodify(s.root .. "/review-draft-" .. draft, ":."))
  api.nvim_buf_set_lines(draft, 0, -1, false, lines)
  b.modified = false
  local source = old and old.text or api.nvim_buf_get_lines(buf, n - 1, n, false)[1]
  local indent = overview and overview.indent
    or vim.fn.strdisplaywidth(source:match("^%s*")) + reply_offset(thread, existing)
  local offset = vim.fn.getwininfo(win)[1].textoff
  if overview then
    indent = math.min(indent, math.max(0, api.nvim_win_get_width(win) - 16))
  end
  local width = math.max(10, api.nvim_win_get_width(win) - offset - indent)
  local height = editing and target.height or 1
  local discussions = overview and {} or at_cursor(s, old and n)
  local after = not overview and thread and thread.last_row or 0
  if not thread then
    for _, t in ipairs(discussions) do
      if not t.example and t.last_row then
        after = t.last_row
      end
    end
  end
  local row = editing and (overview and 0 or target.row) or after > 0 and after + 2 or 1
  local top = old and old.top
    or api.nvim_win_text_height(win, { start_row = n - 1, start_vcol = 0, end_row = n - 1 }).all
  local gap = {
    buf = buf,
    old = old and n,
    mark = discussions[1] and discussions[1].mark,
    after = editing and row + height - 1 or after,
    reply = thread ~= nil,
    editing = editing,
  }
  local edit = M.open_comment(draft, {
    relative = "win",
    win = win,
    bufpos = not old and { n - 1, 0 } or nil,
    row = math.max(0, top - 1 + row),
    col = indent + (old and offset or 0),
    style = "minimal",
    width = width,
    height = math.min(8, math.max(height, #lines)),
  })
  vim.wo[edit].winhighlight = "Normal:ReviewDraft,NormalFloat:ReviewDraft,CursorLine:ReviewCursorLine"
  vim.wo[edit].winbar = ""
  -- Keep the selected old lines behind the editor even when the deletion
  -- fills the entire window and the source cursor is off screen.
  if old then
    old.reader.draft = { win = edit, base = old.base + row - 1, indent = indent + offset }
    api.nvim_win_set_config(old.reader.win, { focusable = false, mouse = false, zindex = 49 })
  end
  local function hide(hidden)
    if old and api.nvim_win_is_valid(old.reader.win) then
      api.nvim_win_set_config(old.reader.win, { hide = hidden })
    end
    api.nvim_win_set_config(edit, { hide = hidden })
    if old and not hidden then
      old.reader.resize()
    end
  end
  -- Keep the modified buffer and its undo history until the source file returns.
  local function resume()
    if
      api.nvim_win_is_valid(edit)
      and api.nvim_get_current_win() == win
      and api.nvim_get_current_buf() == buf
      and api.nvim_win_get_config(edit).hide
    then
      hide(false)
      api.nvim_set_current_win(edit)
    end
  end
  -- Moving between splits of the same file fires WinEnter without BufEnter.
  local on_return = api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = s.group,
    buffer = buf,
    callback = vim.schedule_wrap(resume),
  })
  navigation.buffer_keys(draft, win, function()
    if not b.modified then
      api.nvim_win_close(edit, true)
      return
    end
    hide(true)
    vim.schedule(resume)
  end)
  local spacer
  local function clear_gap()
    s.gap = nil
    if old and s.reader == old.reader then
      navigation.close(s)
    end
    if spacer and api.nvim_buf_is_loaded(buf) then
      api.nvim_buf_del_extmark(buf, draft_ns, spacer)
      spacer = nil
    end
  end
  local function resize()
    if api.nvim_win_is_valid(edit) then
      local rows = api.nvim_win_text_height(edit, {}).all
      local size = math.min(8, math.max(height, rows))
      api.nvim_win_set_height(edit, size)
      local extra = editing and math.max(0, size - height) or size
      if gap.height ~= extra and api.nvim_buf_is_loaded(buf) then
        gap.height = extra
        if gap.mark or old then
          s.gap = gap
          M.draw(s, buf)
          if old then
            old.reader.resize()
          end
        else
          -- The first draft has no thread to reserve rows in. Keep it out of thread navigation.
          local below = overview and editing and n + height - 1 or n
          spacer = api.nvim_buf_set_extmark(buf, draft_ns, below - 1, 0, {
            id = spacer,
            virt_lines_leftcol = true,
            virt_lines = block(reserve_rows({}, gap), overview and overview.gutter or offset),
          })
        end
      end
    end
  end
  resize()
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { buffer = draft, callback = resize })
  api.nvim_create_autocmd("BufWipeout", {
    buffer = draft,
    callback = function()
      api.nvim_del_autocmd(on_return)
      if s.draft == draft then
        s.draft = nil
        clear_gap()
        if overview and s.overview then
          s.overview.refresh()
        end
      end
      if api.nvim_buf_is_loaded(buf) then
        if anchor then
          api.nvim_buf_del_extmark(buf, ns, anchor)
        end
        if (gap.mark or old) and not s.stopped then
          M.draw(s, buf)
        end
      end
    end,
  })
  api.nvim_create_autocmd("BufWriteCmd", {
    buffer = draft,
    callback = function()
      assert(not s.syncing, "A GitHub operation is still running")
      assert(
        not s.stopped
          and api.nvim_buf_is_loaded(buf)
          and (overview and s.overview and s.overview.buf == buf or M.path(s, buf) == path),
        "Review source is no longer open"
      )
      local start, last = first, n
      if overview then
        start, last = overview.first, overview.line
      elseif anchor then
        local pos = api.nvim_buf_get_extmark_by_id(buf, ns, anchor, { details = true })
        assert(pos[1], "Review anchor no longer exists")
        start = pos[1] + 1
        last = pos[3].end_row or start
      end
      assert(last >= start, "Selected lines no longer exist")
      local text = table.concat(api.nvim_buf_get_lines(draft, 0, -1, false), "\n")
      assert(existing or text:match("%S"), "Empty review comment")
      if s.pr and existing and not existing.unsynced then
        assert(existing.pending and existing.mine, "Published comments are read-only")
        assert(
          text:match("%S"),
          "Use " .. require("review.keys").hint("gd") .. " to delete a pending GitHub comment"
        )
      end
      local comment
      if text:match("%S") then
        comment = existing and vim.deepcopy(existing)
          or { author = "you", mine = true, created_at = os.time() }
        comment.body, comment.pending = text, true
      end
      local discussion = thread
        or {
          path = path,
          side = left and "LEFT" or nil,
          base = left and s.base or nil,
          line = last,
          start_line = start < last and start or nil,
          personal = true,
          state = "pending",
        }
      local problem
      if s.pr and comment then
        comment.unsynced = true
        if comment.id then
          comment.previous_body = comment.previous_body or existing.body
        elseif discussion.personal then
          local location
          local source_buf
          if not overview then
            source_buf = buf
          end
          location, problem =
            require("review.project").anchor(s, source_buf, path, start, last, discussion.side)
          if comment.anchor and not vim.deep_equal(comment.anchor, location) then
            problem = "The original selection moved. Check the draft before starting a new comment."
          else
            comment.anchor = location
            if location then
              discussion.reviewed, discussion.reviewed_start = location.line, location.startLine
            elseif overview then
              discussion.reviewed, discussion.reviewed_start = last, start < last and start or nil
            end
          end
        end
        if comment.head and comment.head ~= s.pr.headRefOid then
          problem = "The PR changed since this draft was saved. Check it before starting a new comment."
        end
        comment.head = comment.head or s.pr.headRefOid
      end
      store.save(s, discussion, existing, comment, position)
      clear_gap()
      if not existing then
        discussion.folded = false
      end
      refresh(s, buf, discussion)
      -- The reader positions a discussion on deleted lines, and the overview draws its own rows.
      if not old and not overview then
        M.reveal(s, discussion, win)
      end
      b.modified = false
      if problem then
        vim.notify("Draft saved locally. " .. problem, vim.log.levels.WARN)
      elseif s.pr and comment then
        github.save(s, discussion, comment, position, function()
          refresh(s, buf, discussion)
        end)
      end
      vim.schedule(function()
        if api.nvim_win_is_valid(edit) and not vim.bo[draft].modified then
          api.nvim_win_close(edit, true)
        end
      end)
    end,
  })
  api.nvim_create_autocmd("QuitPre", {
    buffer = draft,
    callback = function()
      b.modified = false
    end,
  })
  vim.keymap.set("n", "q", "<cmd>quit<cr>", { buffer = draft })
  vim.cmd("startinsert!")
end

return M
