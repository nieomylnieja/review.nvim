local api = vim.api
local navigation = require("review.navigation")
local project = require("review.project")
local signs = require("review.signs")
local snapshot = require("review.snapshot")
local ui = require("review.ui")
local M = {}
local View = {}
View.__index = View

local function threads(s)
  local files = {}
  for _, t in ipairs(s.threads) do
    -- Local edits that exist only in the working copy have no position in the PR snapshot.
    local local_only = s.pr and t.personal and (not t.reviewed or t.comments[1].head ~= s.pr.headRefOid)
    if
      not local_only
      and not t.detached
      and t.state ~= "outdated"
      and (not t.unavailable or t.reviewed)
      and #t.comments > 0
    then
      local first, line = ui.thread_range(t)
      if s.pr and t.reviewed then
        first, line = t.reviewed_start or t.reviewed, t.reviewed
      end
      local file = files[t.path] or { LEFT = {}, RIGHT = {} }
      files[t.path] = file
      local side = file[t.side or "RIGHT"]
      side[line] = side[line] or {}
      table.insert(side[line], { thread = t, line = line, first = first < line and first or nil })
    end
  end
  return files
end

-- Code rows are real, selectable lines. Keep their source coordinates separate
-- from both the number gutter and the discussion rows between them.
function View:add(chunks, target)
  local index = #self.rows + 1
  target.file = self.file
  self.rows[index] = target
  self.output[index] = chunks
  return index
end

function View:code(side, first, last, base, gap)
  if first > last then
    return
  end
  local rev = side == "LEFT" and self.file.old or self.file.new
  snapshot.highlight(rev, first, last, base, self.tabstop)
  local notes = self.notes and self.notes[side]
  for line = first, last do
    local items = notes and notes[line]
    local badge = self.badges[side][line]
    local color = base == "ReviewDiffDelete" and "ReviewDiffDeleteNr"
      or base == "ReviewDiffAdd" and "ReviewTreeAdded"
      or "LineNr"
    local symbol = side == "LEFT" and "−" or base == "ReviewDiffAdd" and "+" or " "
    local chunks = {
      { badge and " " or "  ", badge or "LineNr" },
      { ("%" .. self.digits .. "d %s "):format(line, symbol), color },
      gutter = 2,
    }
    vim.list_extend(chunks, rev.chunks[line])
    local row = { line = line, side = side, gap = gap, items = items }
    self:add(chunks, row)
    if items then
      local indent = rev.lines[line]:match("^%s*")
      indent = (" "):rep(vim.fn.strdisplaywidth(indent))
      local rows, targets =
        ui.discussions(self.session, items, indent, self.width - self.offset - 1, self.offset, self.refresh)
      for j, body in ipairs(rows) do
        self:add(body, { line = line, side = side, target = targets[j], part = j })
      end
    end
  end
end

function View:context(first, last, leading, trailing)
  if first > last then
    return
  end
  local start = first + (leading and 0 or 3)
  local stop = last - (trailing and 0 or 3)
  if stop < start then
    return self:code("RIGHT", first, last, "NONE")
  end
  self:code("RIGHT", first, start - 1, "NONE")
  -- A discussion on unchanged code must remain reachable without expanding a gap.
  local function gap(a, b)
    if a > b then
      return
    end
    local expanded = self.expanded[self.file.path][a]
    local count = b - a + 1
    local text = ("%s  %d unchanged line%s"):format(
      expanded and "▾" or "⋯",
      count,
      count == 1 and "" or "s"
    )
    self:add({ { (" "):rep(self.offset - 3), "LineNr" }, { text, "Comment" }, { "", "NONE" } }, { gap = a })
    if expanded then
      self:code("RIGHT", a, b, "NONE", a)
    end
  end
  for _, line in ipairs(self.anchors) do
    if line >= start and line <= stop then
      gap(start, line - 1)
      self:code("RIGHT", line, line, "NONE")
      start = line + 1
    end
  end
  gap(start, stop)
  self:code("RIGHT", stop + 1, last, "NONE")
end

local colors = { A = "ReviewTreeAdded", D = "ReviewDiffDeleteNr" }

function View:section(file, notes)
  self.file, self.notes = file, notes
  local path = file.path
  local viewed = self.session.viewed
  local state = viewed and viewed[path]
  if state == "VIEWED" then
    self.viewed_count = self.viewed_count + 1
  end
  if self.closed[path] == nil then
    self.closed[path] = state == "VIEWED"
      or (state ~= "DISMISSED" and (file.added or 0) + (file.deleted or 0) > 1500 and not notes)
  end
  local heading = { { self.closed[path] and " ▸ " or " ▾ ", "ReviewOpen" }, gutter = 1 }
  if viewed then
    heading[2] = signs.file_marks[state] or { " ", "NONE" }
    heading[3] = { " ", "NONE" }
    heading.gutter = 3
  end
  if file.original and file.original ~= path then
    table.insert(heading, { vim.fn.strtrans(file.original) .. " → ", "ReviewTime" })
  end
  local color = state == "VIEWED" and "ReviewViewed" or colors[file.status] or "ReviewFile"
  table.insert(heading, { vim.fn.strtrans(path), color })
  if file.problem then
    table.insert(heading, { "   " .. file.problem, "ReviewTime" })
  else
    if file.added > 0 then
      table.insert(heading, { "   +" .. file.added, "ReviewTreeAdded" })
    end
    if file.deleted > 0 then
      table.insert(heading, { "   -" .. file.deleted, "ReviewDiffDeleteNr" })
    end
    if file.added + file.deleted == 0 then
      table.insert(
        heading,
        { "   " .. (file.status == "R" and "renamed" or "no text changes"), "ReviewTime" }
      )
    end
  end
  table.insert(heading, { "", "ReviewBlock" })
  local header = self:add(heading, { header = true })
  self.headers[#self.headers + 1] = header
  if file.problem or self.closed[path] then
    return
  end
  self.expanded[path] = self.expanded[path] or {}
  self.badges = { LEFT = {}, RIGHT = {} }
  for side, group in pairs(notes or {}) do
    for _, items in pairs(group) do
      for _, item in ipairs(items) do
        local n = item.first or item.line
        self.badges[side][n] = signs.group(item.thread, self.badges[side][n])
      end
    end
  end
  self.anchors = vim.tbl_keys(notes and notes.RIGHT or {})
  table.sort(self.anchors)
  local next_line = 1
  for i, h in ipairs(file.hunks) do
    local first, removed, start, added = unpack(h)
    local after = added == 0 and start + 1 or start
    self:context(next_line, after - 1, i == 1, false)
    table.insert(self.changes, #self.rows + 1)
    self:code("LEFT", first, first + removed - 1, "ReviewDiffDelete")
    self:code("RIGHT", start, start + added - 1, "ReviewDiffAdd")
    next_line = after + added
  end
  self:context(next_line, #file.new.lines, #file.hunks == 0, true)
end

local function restore(rows, old)
  if not old or not old.file then
    return
  end
  local fallback
  for i, row in ipairs(rows) do
    if row.file.path == old.file.path then
      if row.header or (old.gap and old.gap == row.gap and not row.line) then
        fallback = i
      end
      if old.line and old.line == row.line and row.side == old.side then
        if not row.target then
          if not old.target then
            return i
          end
          fallback = i
        elseif old.target then
          local a, b = old.target, row.target
          if a.thread == b.thread or (a.thread.key and a.thread.key == b.thread.key) then
            if row.part == b.header then
              fallback = i
            end
            if
              (a.comment == b.comment or a.comment.id and a.comment.id == b.comment.id)
              and old.part - a.header == row.part - b.header
            then
              return i
            end
          end
        end
      elseif not old.line and old.gap and old.gap == row.gap then
        return i
      end
    end
  end
  return fallback
end

function View:label()
  local row = self.rows[api.nvim_win_get_cursor(self.win)[1]]
  local file = row and row.file
  if file == self.current then
    return
  end
  self.current = file
  local label = vim.fn.strtrans(self.session.label)
  local path = file and vim.fn.strtrans(file.path) or ""
  local position = ("%d/%d"):format(file and file.index or 0, #self.files)
  local progress = ""
  if self.session.viewed then
    local count = ("%d/%d viewed"):format(self.viewed_count, #self.files)
    local fixed = "  Review  " .. count .. "     " .. path .. "   " .. position .. "  "
    local available = self.width - vim.fn.strdisplaywidth(fixed)
    if vim.fn.strdisplaywidth(label) > available then
      label = "PR #" .. self.session.pr.number
      if #label > available then
        label = ""
      end
    end
    progress = "  %#ReviewTreeAdded#" .. count .. "%*"
  end
  vim.wo[self.win].winbar = ("  %%#ReviewHeading#Review%%*%s   %%<%s%%= %%#%s#%s%%*   %s  "):format(
    progress,
    label:gsub("%%", "%%%%"),
    file and colors[file.status] or "ReviewFile",
    path:gsub("%%", "%%%%"),
    position
  )
end

function View:draw()
  local s = self.session
  if
    s.stopped
    or s.overview ~= self
    or not api.nvim_win_is_valid(self.win)
    or api.nvim_win_get_buf(self.win) ~= self.buf
  then
    return
  end
  if s.draft or self.menu or api.nvim_get_current_tabpage() ~= self.tab then
    return
  end
  api.nvim_win_call(self.win, function()
    local saved = vim.fn.winsaveview()
    local old = self.rows[saved.lnum]
    self.width = api.nvim_win_get_width(self.win)
    self.rows, self.output, self.headers, self.changes = {}, {}, {}, {}
    self.viewed_count = 0
    self.current = false
    local items = threads(s)
    for i, file in ipairs(self.files) do
      file.index = i
      self:section(file, items[file.path])
    end
    if #self.rows == 0 then
      self.file = nil
      self:add({ { "", "Normal" }, { "No changed files", "Comment" }, { "", "NONE" } }, {})
    end
    navigation.write(self.buf, self.output, true)
    self.output = nil
    local row = restore(self.rows, old) or math.min(saved.lnum, #self.rows)
    saved.topline = math.max(1, saved.topline + row - saved.lnum)
    saved.lnum = row
    vim.fn.winrestview(saved)
    self:label()
  end)
end

function View:load(s)
  s = s or self.session
  local ok, files = pcall(snapshot.load, s)
  if not ok then
    vim.notify("Cannot load review overview. " .. tostring(files), vim.log.levels.ERROR)
    return false
  end
  -- Keep manual folds when a refresh leaves the viewed state unchanged.
  if s.viewed and s ~= self.session then
    for path, state in pairs(s.viewed) do
      local old = self.session.viewed[path]
      if not old then
        self.closed[path] = nil
      elseif old ~= state then
        self.closed[path] = state == "VIEWED"
      end
    end
  end
  self.files, self.version, self.reload = files, s.files, nil
  local max = 0
  for _, file in ipairs(files) do
    if file.new then
      max = math.max(max, #file.new.lines, #file.old.lines)
    end
  end
  self.digits = math.max(3, #tostring(max))
  self.offset = self.digits + 5
  return true
end

function View:view_changed(path, marked)
  self.closed[path] = marked
  self:draw()
end

function View:fold(key)
  local row = self.rows[vim.fn.line(".")]
  if not row or not row.file then
    return
  end
  local path = row.file.path
  local function closed(before)
    if key == "za" then
      return not before
    end
    return key == "zc" or key == "zM"
  end
  if key == "zM" or key == "zR" then
    for _, file in ipairs(self.files) do
      self.closed[file.path] = closed()
    end
  elseif row.target then
    local t = row.target.thread
    t.folded = closed(t.folded)
  elseif row.gap then
    local gaps = self.expanded[path]
    gaps[row.gap] = not closed(not gaps[row.gap])
  elseif row.items then
    local value = closed(row.items[1].thread.folded)
    for _, item in ipairs(row.items) do
      item.thread.folded = value
    end
  else
    self.closed[path] = closed(self.closed[path])
  end
  self:draw()
end

function View:jump(index, step)
  local pos = vim.fn.line(".")
  local count = vim.v.count1
  for i = 1, #index do
    local line = index[step == 1 and i or #index - i + 1]
    if (line - pos) * step > 0 then
      count = count - 1
      if count == 0 then
        return api.nvim_win_set_cursor(self.win, { line, 0 })
      end
    end
  end
end

function View:comment(visual, deleting)
  local s = self.session
  local a, b = vim.fn.line("."), vim.fn.line(".")
  if visual then
    b = vim.fn.line("v")
    vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
    a, b = math.min(a, b), math.max(a, b)
  end
  local row = self.rows[b]
  if not row or not row.line or self.version ~= s.files then
    return vim.notify("Select a line of code or a discussion")
  end
  local target = row.target
  if deleting and (not target or not target.comment.pending or not target.comment.mine) then
    return vim.notify("Move to your pending comment to delete it")
  end
  if visual then
    local expected = row.line
    if self.rows[a].target or target then
      return vim.notify("Start and end the selection on code")
    end
    for i = b, a, -1 do
      local other = self.rows[i]
      if not other.target then
        if other.file ~= row.file or other.side ~= row.side or other.line ~= expected then
          return vim.notify("Select consecutive lines on one side of a single file", vim.log.levels.WARN)
        end
        expected = expected - 1
      end
    end
    api.nvim_win_set_cursor(self.win, { b, 0 })
  end
  local function open(action)
    self.menu = nil
    if
      not action
      or action == "Cancel"
      or s.stopped
      or api.nvim_get_current_buf() ~= self.buf
      or self.rows[b] ~= row
      or self.version ~= s.files
    then
      return
    end
    if action == "Delete" then
      return ui.delete(s, target)
    end
    local first = target and (target.thread.reviewed_start or target.thread.start_line) or self.rows[a].line
    local anchor = b
    if target then
      if action == "Edit" then
        anchor = b - row.part + target.row
      else
        while
          self.rows[anchor + 1]
          and self.rows[anchor + 1].target
          and self.rows[anchor + 1].target.thread == target.thread
        do
          anchor = anchor + 1
        end
      end
    end
    local indent = #vim.fn.getline(anchor):match("^%s*")
    if target and action == "Reply" then
      indent = #vim.fn.getline(b - row.part):match("^%s*") + 2
    end
    if anchor < vim.fn.line("w0") or anchor >= vim.fn.line("w$") then
      api.nvim_win_set_cursor(self.win, { anchor, 0 })
      vim.cmd("normal! zz")
    end
    ui.comment(s, target and anchor or a, target, action == "Edit", nil, {
      path = row.file.path,
      side = row.side,
      first = first,
      line = row.line,
      row = anchor,
      gutter = self.offset,
      indent = self.offset + indent,
    })
  end
  if target then
    self.menu = true
    return navigation.choose(s, target, deleting, open)
  end
  open("New")
end

-- Keep the real file, its LSP clients and NvimTree in the original review tab.
function View:source()
  local s = self.session
  if not api.nvim_tabpage_is_valid(s.tab) then
    vim.notify("The original review tab was closed. Reopen review mode.", vim.log.levels.WARN)
    return false
  end
  api.nvim_set_current_tabpage(s.tab)
  local function normal(win)
    return api.nvim_win_get_config(win).relative == "" and vim.bo[api.nvim_win_get_buf(win)].buftype == ""
  end
  if not normal(api.nvim_get_current_win()) then
    for _, win in ipairs(api.nvim_tabpage_list_wins(s.tab)) do
      if normal(win) then
        api.nvim_set_current_win(win)
        return true
      end
    end
    vim.cmd.vnew()
  end
  return true
end

function View:open()
  local row = self.rows[vim.fn.line(".")]
  if not row or not row.file or self.version ~= self.session.files then
    return
  end
  if row.gap and not row.line then
    return self:fold("za")
  end
  local s, path = self.session, row.file.path
  if not self:source() then
    return
  end
  if s.files[path] == "D" then
    if not require("review.tree").show_deleted(s, path) then
      return
    end
  else
    local full = s.root .. "/" .. path
    if vim.fn.filereadable(full) == 0 and vim.fn.bufloaded(full) == 0 then
      return vim.notify("File unavailable in this worktree. " .. path, vim.log.levels.WARN)
    end
    local buf = vim.fn.bufadd(full)
    vim.bo[buf].buflisted = true
    if api.nvim_get_current_buf() ~= buf then
      api.nvim_win_set_buf(0, buf)
    end
    ui.draw(s, buf)
    if row.side == "LEFT" then
      return navigation.jump_deleted(s, row.line, ui)
    end
  end
  local line = row.line or 1
  if s.pr and row.side == "RIGHT" then
    line = project.line_map(s, api.nvim_get_current_buf(), path)(line)
    if not line then
      return vim.notify("This line has changed locally. Showing the working file.")
    end
  end
  api.nvim_win_set_cursor(0, { math.min(line, api.nvim_buf_line_count(0)), 0 })
  vim.cmd("normal! zvzz")
end

function View:bind()
  local s = self.session
  local function map(key, desc, fn, mode)
    vim.keymap.set(mode or "n", key, fn, { buffer = self.buf, desc = desc, nowait = true })
  end
  map("q", "Return to review", function()
    M.close(s)
  end)
  map("<CR>", "Open full file", function()
    self:open()
  end)
  for _, dir in ipairs({ "]", "[" }) do
    local step = dir == "]" and 1 or -1
    local direction = step == 1 and "Next " or "Previous "
    map(dir .. "f", direction .. "file", function()
      self:jump(self.headers, step)
    end)
    map(dir .. "c", direction .. "change", function()
      self:jump(self.changes, step)
    end)
  end
  local folds = {
    za = "Toggle file, context or thread",
    zc = "Close file, context or thread",
    zo = "Open file, context or thread",
    zM = "Collapse all files",
    zR = "Expand all files",
  }
  for key, desc in pairs(folds) do
    map(key, desc, function()
      self:fold(key)
    end)
  end
  map("<leader>ga", "Start a thread, reply or edit", function()
    self:comment()
  end)
  map("<leader>ga", "Comment on selected lines", function()
    self:comment(true)
  end, "x")
  map("<leader>gd", "Delete pending comment", function()
    self:comment(false, true)
  end)
  map("<leader>gu", "Refresh review", require("review").refresh)
  map("<leader>gt", "Review threads in Trouble", function()
    if self:source() then
      require("trouble").toggle("review")
    end
  end)
  if s.pr then
    map("<leader>gv", "Toggle file viewed on GitHub", function()
      local row = self.rows[vim.fn.line(".")]
      if row and row.file then
        require("review").toggle_viewed(s, row.file.path)
      end
    end)
    map("<leader>gs", "Submit review", function()
      require("review.github").submit(s)
    end)
    map("<leader>gR", "Resolve or reopen thread", function()
      local target = self.rows[vim.fn.line(".")].target
      if target then
        ui.resolve(s, target.thread)
      end
    end)
  end
  for _, key in ipairs({ "K", "<leader>gi", "<leader>gx" }) do
    local external = key == "<leader>gx"
    map(key, external and "Open image externally" or "Preview review image", function()
      local target = self.rows[vim.fn.line(".")].target
      if target then
        ui.preview(s, external, nil, target.thread)
      end
    end)
  end
end

function M.close(s)
  local view = s.overview
  if not view then
    return
  end
  if s.draft then
    return vim.notify("Finish the current draft first")
  end
  s.overview = nil
  if api.nvim_win_is_valid(view.win) and api.nvim_win_get_buf(view.win) == view.buf then
    if api.nvim_tabpage_is_valid(s.tab) then
      api.nvim_set_current_tabpage(s.tab)
    end
    if #api.nvim_list_wins() > 1 then
      api.nvim_win_close(view.win, true)
    end
  end
  if api.nvim_buf_is_valid(view.buf) then
    api.nvim_buf_delete(view.buf, { force = true })
  end
end

function M.show(s)
  if s.draft then
    return vim.notify("Finish the current draft first")
  end
  navigation.close(s)
  local view = s.overview
  if view and api.nvim_win_is_valid(view.win) and api.nvim_win_get_buf(view.win) == view.buf then
    api.nvim_set_current_win(view.win)
    return
  end
  if view then
    M.close(s)
  end
  view = setmetatable({ session = s, rows = {}, expanded = {}, closed = {}, tabstop = vim.bo.tabstop }, View)
  if not view:load() then
    return
  end
  vim.cmd.tabnew()
  view.buf, view.win, view.tab =
    api.nvim_get_current_buf(), api.nvim_get_current_win(), api.nvim_get_current_tabpage()
  local buf = view.buf
  local b, w = vim.bo[buf], vim.wo[view.win]
  b.buftype, b.bufhidden, b.buflisted, b.swapfile = "nofile", "wipe", false, false
  b.undolevels = -1
  api.nvim_buf_set_name(buf, "review://overview/" .. buf)
  b.filetype = "review-overview"
  -- The new tab briefly held an unnamed startup buffer with project mappings.
  s.buffers[buf] = nil
  w.number, w.relativenumber, w.signcolumn, w.foldcolumn = false, false, "no", "0"
  w.wrap, w.cursorline, w.list, w.foldenable = false, false, false, false
  api.nvim_create_autocmd("CursorMoved", {
    buffer = buf,
    group = s.group,
    callback = function()
      if api.nvim_win_is_valid(view.win) then
        view:label()
      end
    end,
  })
  s.overview = view
  view.refresh = function()
    if view.queued or s.stopped then
      return
    end
    view.queued = true
    vim.schedule(function()
      view.queued = nil
      if s.overview == view and not s.stopped then
        view:draw()
      end
    end)
  end
  view:bind()
  api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    group = s.group,
    callback = function()
      if s.overview == view then
        s.overview = nil
      end
    end,
  })
  api.nvim_create_autocmd("TabEnter", {
    buffer = buf,
    group = s.group,
    callback = function()
      if view.reload or view.version ~= s.files then
        if not view:load() then
          return
        end
      end
      view:draw()
    end,
  })
  view:draw()
end

return M
