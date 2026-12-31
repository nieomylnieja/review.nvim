local api = vim.api
local M = {}
local ns = api.nvim_create_namespace("review.threads")
local moves = { j = 1, k = -1 }
local folds = {
  za = "Toggle discussion",
  zo = "Open discussion",
  zc = "Close discussion",
  zA = "Toggle discussions on line",
  zO = "Open discussions on line",
  zC = "Close discussions on line",
  zm = "Fold more",
  zr = "Fold less",
  zM = "Close all folds",
  zR = "Open all folds",
}

local function mark_at(line)
  return api.nvim_buf_get_extmarks(0, ns, { line - 1, 0 }, { line - 1, -1 }, {
    type = "virt_lines",
    limit = 1,
  })[1]
end

function M.write(buf, rows, deleted)
  local lines, gutter = {}, {}
  for i, chunks in ipairs(rows) do
    local text = ""
    gutter[i] = chunks.gutter or (deleted and (chunks[2][2] == "ReviewDiffDeleteNr" and 2 or 1) or 0)
    for j = gutter[i] + 1, #chunks do
      text = text .. chunks[j][1]
    end
    lines[i] = text
  end
  if deleted then
    vim.bo[buf].readonly = false
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  for i, chunks in ipairs(rows) do
    local col = 0
    if deleted then
      -- Keep the gutter out of yanks and selections. Use a low-priority range
      -- for the background because Neovim paints line_hl_group over changed spans.
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
        virt_text = vim.list_slice(chunks, 1, gutter[i]),
        virt_text_pos = "inline",
        end_row = i,
        hl_group = chunks[#chunks][2],
        hl_eol = true,
        priority = 5,
      })
    end
    for j = gutter[i] + 1, #chunks do
      local chunk = chunks[j]
      local last = col + #chunk[1]
      if last > col and chunk[2] ~= "NONE" then
        api.nvim_buf_set_extmark(buf, ns, i - 1, col, { end_col = last, hl_group = chunk[2] })
      end
      col = last
    end
  end
  vim.bo[buf].modifiable = false
  if deleted then
    vim.bo[buf].modified, vim.bo[buf].readonly = false, true
  end
end

-- Copy exactly the rows Neovim drew, including folds, attachments and replies.
local function fill(s, buf, hunk)
  if hunk then
    local owners, targets = {}, {}
    for i in ipairs(hunk.rows) do
      local target = hunk.targets and hunk.targets[i] or { old = hunk.first + i - 1, base = i }
      targets[i], owners[i] = target, target.thread and target.thread.mark or 0
    end
    M.write(buf, hunk.rows, true)
    return owners, targets
  end
  local mark = mark_at(vim.fn.line("."))
  local view = s.views[api.nvim_get_current_buf()][mark[1]]
  M.write(buf, view.rows)
  return view.owners, view.targets
end

function M.close(s)
  local view = s.reader
  s.reader = nil
  if view and api.nvim_win_is_valid(view.win) and api.nvim_win_get_buf(view.win) == view.buf then
    -- Closing from the draft's BufWipeout suppresses nested buffer events.
    view.restore()
    api.nvim_win_close(view.win, false)
  end
end

local function has_neighbor(source, direction)
  return api.nvim_win_call(source, function()
    return vim.fn.winnr(direction) ~= vim.fn.winnr()
  end)
end

local function mapped(source, key)
  return api.nvim_win_call(source, function()
    local map = vim.fn.maparg(key, "n", false, true)
    -- Neovim maps some keys by itself, such as Ctrl-l, and describes them as ":help CTRL-L-default".
    return next(map) ~= nil and not (map.desc or ""):find("^:help .*%-default$")
  end)
end

-- A comment float has no split neighbors. Run the user's mappings from its source window.
-- Without a mapping, these keys are ordinary motions that must stay in the comment.
function M.buffer_keys(buf, source, leave)
  local function map(key, desc, direction)
    if not mapped(source, key) then
      return
    end
    vim.keymap.set("n", key, function()
      if not api.nvim_win_is_valid(source) then
        return
      end
      if direction and not has_neighbor(source, direction) then
        return
      end
      local count = vim.v.count > 0 and vim.v.count or ""
      api.nvim_set_current_win(source)
      leave()
      if api.nvim_get_current_win() == source then
        api.nvim_feedkeys(count .. vim.keycode(key), "mi", false)
      end
    end, { buffer = buf, nowait = true, desc = desc })
  end
  map("H", "Previous buffer")
  map("L", "Next buffer")
  for direction, name in pairs({ h = "left", j = "lower", k = "upper", l = "right" }) do
    map("<C-" .. direction .. ">", "Go to " .. name .. " window", direction)
  end
end

local function between(s, line, down)
  local state = s.diffs[api.nvim_get_current_buf()]
  local gap = down and line or line - 1
  local deleted = state and state.blocks and state.blocks[gap]
  local comments = gap > 0 and mark_at(gap)
  if comments and (down or not deleted) then
    return true
  end
  return deleted ~= nil, deleted
end

function M.choose(s, target, deleting, open)
  if deleting then
    local remote = not vim.tbl_contains(target.thread.drafts, target.comment)
    local prompt = remote and "Delete pending comment on GitHub?"
      or target.comment.id and "Discard edit?"
      or "Delete draft?"
    vim.ui.select({ "Delete", "Cancel" }, { prompt = prompt, kind = "review_comment" }, open)
  elseif s.pr and target.comment.mine and not target.comment.pending then
    vim.notify("Published comment. Writing a pending reply.")
    open("Reply")
  elseif target.comment.mine then
    vim.ui.select({ "Edit", "Reply" }, { prompt = "Your comment", kind = "review_comment" }, open)
  else
    open("Reply")
  end
end

-- The first deleted row can be above the window. Keep a single screen position
-- for it and expose only the part of the reader that overlaps the source.
local function deleted_view(s, source, gap)
  local file = api.nvim_win_get_buf(source)
  local scrolloff = vim.wo[source].scrolloff
  local anchor = api.nvim_win_get_cursor(source)
  -- The reader now supplies the scroll margin. The parked file cursor must
  -- be able to reach the edge of the window without recentering the file.
  vim.wo[source][0].scrolloff = 0

  local function above()
    local previous = mark_at(gap)
    local extra = previous and #s.views[file][previous[1]].rows or 0
    local tail = api.nvim_win_text_height(source, {
      start_row = gap - 1,
      end_row = gap - 1,
      start_vcol = vim.fn.virtcol(".") - 1,
    })
    return vim.fn.winline() + tail.all - 1 + extra
  end

  local offset = gap > 0 and above() or 0
  return function(index, count, height)
    local margin = math.min(scrolloff, math.floor((height - 1) / 2))
    local bottom = math.max(margin, height - 1 - scrolloff)
    offset = math.max(margin + 1 - index, math.min(offset, bottom + 1 - index))
    local last = api.nvim_buf_line_count(file)
    if gap == 0 then
      offset = math.min(0, offset)
    elseif gap == last then
      offset = math.max(math.min(1, height - count), offset)
    end
    if offset > 0 then
      if vim.fn.line(".") ~= gap then
        api.nvim_win_set_cursor(source, anchor)
      end
      local delta = math.min(above() - offset, vim.fn.winline() - 1)
      if delta ~= 0 then
        local key = delta > 0 and "<C-e>" or "<C-y>"
        vim.cmd.normal({ args = { math.abs(delta) .. vim.keycode(key) }, bang = true })
      end
      offset = math.min(height - 1, above())
    elseif offset + count < height and gap < last then
      -- Neovim counts virtual lines before the next real line as topfill.
      vim.fn.winrestview({ lnum = gap + 1, topline = gap + 1, topfill = count + offset })
    end
    local row = math.max(0, offset)
    return row, math.min(height, offset + count) - row, row - offset + 1
  end
end

local function enter(s, down, ui, hunk, selected_line)
  M.close(s)
  local source = api.nvim_get_current_win()
  local source_buf = api.nvim_win_get_buf(source)
  local actions = s.buffers[source_buf].n
  -- Relative numbers follow the source cursor while focus is in the reader.
  local origin
  if not down and (not hunk or hunk.gap > 0) then
    origin = vim.fn.winsaveview()
    vim.cmd("normal! gk")
  end
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].tabstop = vim.bo.tabstop
  local owners, targets = fill(s, buf, hunk)
  local initial = down and 1 or #owners
  if selected_line then
    for i, target in ipairs(targets) do
      if target.old == selected_line then
        initial = i
        break
      end
    end
  end
  local saved_scrolloff = vim.wo[source][0].scrolloff
  local position = hunk and deleted_view(s, source, hunk.gap)
  local top, current
  local function layout(index, opening)
    current = index
    local info = vim.fn.getwininfo(source)[1]
    local row, height
    if position then
      row, height, top = position(index, #hunk.lines_at, info.height)
    else
      row = math.min(vim.fn.winline(), info.height - 1)
      height = math.min(#owners, info.height - row)
    end
    return {
      relative = "win",
      win = source,
      row = row,
      col = hunk and 0 or info.textoff,
      width = math.max(1, info.width - (hunk and 0 or info.textoff)),
      height = height,
      style = opening and "minimal" or nil,
      border = "none",
    }
  end
  local first = hunk and (down and hunk.starts[initial] or #hunk.lines_at) or initial
  local win = ui.open_comment(buf, layout(first, true))
  local reader = { win = win, buf = buf, source = source_buf, source_win = source }
  s.reader = reader
  -- The reader has one buffer line per original line. Its viewport and
  -- scroll margins count screen rows, including partial lines at the top.
  local function screen_row()
    local line = api.nvim_win_get_cursor(win)[1]
    if not hunk then
      return line
    end
    if reader.draft then
      return hunk.starts[line + 1] - 1
    end
    local start = hunk.starts[line]
    if hunk.starts[line + 1] == start + 1 then
      return start
    end
    return start
      + api.nvim_win_call(win, function()
        return math.floor((vim.fn.virtcol(".") - 1) / hunk.width)
      end)
  end
  local function align()
    if position then
      local line = hunk.lines_at[top]
      api.nvim_win_call(win, function()
        vim.fn.winrestview({ topline = line, skipcol = (top - hunk.starts[line]) * (hunk.width or 0) })
      end)
    end
  end
  local function active()
    return api.nvim_win_is_valid(win)
      and api.nvim_win_is_valid(source)
      and api.nvim_win_get_buf(source) == source_buf
  end
  function reader.resize()
    if not active() then
      return
    end
    local draft = reader.draft
    if draft then
      if not api.nvim_win_is_valid(draft.win) or api.nvim_win_get_config(draft.win).hide then
        return
      end
      -- The reserved draft rows are part of the deletion while editing.
      M.write(buf, hunk.rows, true)
      api.nvim_win_set_cursor(win, { draft.base, 0 })
    end
    if hunk and hunk.width and api.nvim_win_get_width(win) ~= hunk.width then
      api.nvim_win_set_width(win, hunk.width)
    end
    local index = screen_row()
    local config = api.nvim_win_call(source, function()
      return layout(index)
    end)
    local old = api.nvim_win_get_config(win)
    if
      old.row ~= config.row
      or old.col ~= config.col
      or old.width ~= config.width
      or old.height ~= config.height
    then
      api.nvim_win_set_config(win, config)
    end
    align()
    if draft then
      local col = math.min(draft.indent, config.width - 1)
      api.nvim_win_set_config(draft.win, {
        relative = "win",
        win = source,
        row = config.row + index - top + 1,
        col = col,
        width = config.width - col,
      })
    end
  end
  -- The diagram above a reply can grow after the user has entered the reader.
  function reader.refresh()
    if not active() or reader.draft then
      return
    end
    local cursor = api.nvim_win_get_cursor(win)
    local selected = targets[cursor[1]]
    api.nvim_win_call(source, function()
      owners, targets = fill(s, buf, hunk)
    end)
    for _, target in ipairs(targets) do
      if target.comment == selected.comment and target.old == selected.old then
        local row = target.base or 0
        if target.comment then
          local offset = cursor[1] - (selected.base or 0) - selected.header
          row = row + math.min(target.header + offset, target.row + target.height - 1)
        end
        api.nvim_win_set_cursor(win, { row, cursor[2] })
        break
      end
    end
    reader.resize()
  end
  vim.wo[win].winhighlight = hunk and "NormalFloat:Normal,NonText:Normal"
    or "Normal:ReviewBlock,NormalFloat:ReviewBlock,CursorLine:ReviewCursorLine"
  vim.wo[win].cursorline = not hunk
  -- The source cursor parks on a neighboring line while the reader owns the deleted row.
  local hide_source_line = hunk and vim.wo[source].cursorline
  if hide_source_line then
    vim.wo[source][0].cursorline = false
  end
  vim.wo[win].scrolloff = 0
  vim.wo[win].wrap = hunk ~= nil and hunk.width ~= false
  if hunk and hunk.width then
    vim.wo[win].showbreak = (" "):rep(hunk.gutter)
    vim.wo[win].smoothscroll = true
  end
  api.nvim_win_set_cursor(win, { initial, 0 })
  if hunk and not down and first > hunk.starts[initial] then
    vim.cmd("normal! $g0")
  else
    vim.cmd("normal! ^")
  end
  align()

  -- Threads that end on the same line can start on different lines.
  local focused, range
  local function focus(thread)
    if focused == thread then
      return
    end
    if range and api.nvim_buf_is_loaded(source_buf) then
      api.nvim_buf_del_extmark(source_buf, ns, range)
    end
    focused, range = thread, nil
    if thread and thread.range and thread.side ~= "LEFT" then
      range = ui.highlight(source_buf, thread.start_line, thread.line)
    end
  end
  local function follow()
    local index = api.nvim_win_get_cursor(win)[1]
    focus(targets[index].thread)
    if hunk and not reader.draft and current ~= screen_row() then
      reader.resize()
    end
  end
  follow()
  api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = follow })
  function reader.restore()
    focus(nil)
    if hunk and api.nvim_win_is_valid(source) and api.nvim_win_get_buf(source) == source_buf then
      vim.wo[source][0].scrolloff = saved_scrolloff
      if hide_source_line then
        vim.wo[source][0].cursorline = true
      end
    end
  end
  api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      if s.reader == reader then
        s.reader = nil
        reader.restore()
      end
    end,
  })

  local function leave(below)
    -- Closing a nested selector changes Neovim's previous window, often to the tree.
    if api.nvim_win_is_valid(source) and api.nvim_get_current_win() == win then
      api.nvim_set_current_win(source)
    end
    M.close(s)
    if api.nvim_get_current_win() ~= source then
      return
    end
    if origin and below ~= false then
      vim.fn.winrestview(origin)
    elseif hunk and vim.fn.line(".") > hunk.gap then
      if not below and hunk.gap > 0 then
        vim.cmd("normal! gk")
      end
    elseif below then
      vim.cmd("normal! gj")
    end
  end
  local function map(key, action, desc)
    vim.keymap.set(
      "n",
      key,
      action,
      { buffer = buf, silent = true, nowait = true, desc = desc or actions[key] }
    )
  end
  map("q", leave)
  map("<Esc>", leave)
  map("<leader>gu", function()
    leave(false)
    require("review").refresh()
  end, "Refresh review")
  M.buffer_keys(buf, source, leave)
  if actions["<leader>gi"] then
    vim.keymap.set(
      "n",
      "K",
      "<leader>gi",
      { buffer = buf, remap = true, nowait = true, desc = actions["<leader>gi"] }
    )
  end
  for key, step in pairs(moves) do
    if hunk then
      -- Native line scrolling can move the float's topline without a CursorMoved event.
      vim.keymap.set("n", step == 1 and "<C-e>" or "<C-y>", key, { buffer = buf, remap = true })
      local wheel = step == 1 and "<ScrollWheelDown>" or "<ScrollWheelUp>"
      map(wheel, function()
        local hover = vim.fn.getmousepos().winid
        if hover ~= source and hover ~= win then
          return api.nvim_feedkeys(vim.keycode(wheel), "ni", false)
        end
        local lines = tonumber(vim.opt.mousescroll:get().ver) or 3
        api.nvim_feedkeys(key:rep(lines), "mi", false)
      end)
    end
    map(key, function()
      local wrapped = hunk and hunk.width and vim.v.count == 0
      local line = wrapped and screen_row() or vim.fn.line(".")
      local last = wrapped and #hunk.lines_at or #owners
      if line == (step == 1 and last or 1) then
        local gap = hunk and hunk.gap or api.nvim_win_get_cursor(source)[1]
        local state = s.diffs[source_buf]
        local following = not hunk and step == 1 and state and state.blocks and state.blocks[gap]
        local previous = hunk
          and step == -1
          and gap > 0
          and api.nvim_win_call(source, function()
            return mark_at(gap)
          end)
        if following then
          leave(false)
          enter(s, true, ui, following)
        elseif previous then
          leave(false)
          enter(s, true, ui)
          vim.cmd("normal! G^")
        else
          leave(step == 1)
        end
      else
        vim.cmd.normal({ args = { wrapped and "g" .. key or vim.v.count1 .. key }, bang = true })
        if hunk then
          follow()
        end
      end
    end)
  end
  for key in pairs(folds) do
    map(key, function()
      local cursor = api.nvim_win_get_cursor(win)
      local selected = owners[cursor[1]]
      local target = targets[cursor[1]]
      if not target.thread then
        return
      end
      local offset = cursor[1] - (vim.fn.index(owners, selected) + 1)
      -- Keep the reader focused and preserve the return position for entry from below.
      api.nvim_win_call(source, function()
        ui.fold(s, key, selected, target.old)
        owners, targets = fill(s, buf, hunk)
      end)
      local first = vim.fn.index(owners, selected) + 1
      if first == 0 then
        return leave(false)
      elseif owners[first + offset] == selected then
        api.nvim_win_set_cursor(win, { first + offset, cursor[2] })
      else
        -- Skip the divider when a collapsed reply no longer has a row.
        local header = targets[first]
        api.nvim_win_set_cursor(win, { header.header + (header.base or 0), 0 })
        vim.cmd("normal! ^")
      end
      reader.resize()
    end)
  end
  local menu
  local function old_position(target)
    if not hunk then
      return
    end
    local offset = api.nvim_win_get_config(win).row - top
    return {
      line = target.old,
      text = api.nvim_buf_get_lines(buf, target.base - 1, target.base, false)[1],
      top = offset + hunk.starts[target.base + 1],
      base = target.base,
      reader = reader,
    }
  end
  local function compose(first, target, editing, old)
    if old then
      api.nvim_set_current_win(source)
    else
      leave(false)
    end
    if api.nvim_get_current_win() == source then
      ui.comment(s, first, target, editing, old)
    end
  end
  local function annotate(first, last)
    local target = targets[last]
    if target.thread or targets[first].thread then
      return vim.notify("Select deleted code lines")
    end
    compose(targets[first].old, nil, nil, old_position(target))
  end
  local function select_action(deleting)
    local target = targets[vim.fn.line(".")]
    if not target.thread then
      if not deleting then
        annotate(vim.fn.line("."), vim.fn.line("."))
      end
      return
    end
    local old = old_position(target)
    if deleting then
      if
        vim.fn.line(".") < target.header + (target.base or 0)
        or not target.comment.pending
        or not target.comment.mine
      then
        vim.notify("Move to your pending comment to delete it")
        return
      end
    end
    local function open(action)
      -- Dressing can deliver a cancellation after the next menu has opened.
      if menu ~= open then
        return
      end
      menu = nil
      if s.stopped or not s.reader or s.reader.win ~= win then
        return
      end
      if api.nvim_get_current_win() ~= win then
        M.close(s)
        return
      end
      if not action or action == "Cancel" then
        return
      end
      if action == "Delete" then
        leave(false)
        if api.nvim_get_current_win() == source then
          ui.delete(s, target)
        end
      else
        compose(nil, target, action == "Edit", old)
      end
    end
    menu = open
    M.choose(s, target, deleting, open)
  end
  if actions["<leader>ga"] then
    map("<leader>ga", select_action)
    if hunk then
      vim.keymap.set("x", "<leader>ga", function()
        local first, last = vim.fn.line("v"), vim.fn.line(".")
        vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
        annotate(math.min(first, last), math.max(first, last))
      end, { buffer = buf, desc = "Comment on deleted lines" })
    end
  end
  map("<leader>gd", function()
    select_action(true)
  end, "Delete pending comment")
  for lhs in pairs(actions) do
    if lhs == "<leader>gR" then
      map(lhs, function()
        local thread = targets[vim.fn.line(".")].thread
        if not thread then
          return
        end
        leave(false)
        if api.nvim_get_current_win() == source then
          ui.resolve(s, thread)
        end
      end)
    elseif hunk and (lhs == "<leader>gi" or lhs == "<leader>gx") then
      map(lhs, function()
        local line = targets[vim.fn.line(".")].old
        leave(false)
        ui.preview(s, lhs == "<leader>gx", line)
      end)
    elseif vim.startswith(lhs, "<leader>g") and lhs ~= "<leader>ga" then
      map(lhs, function()
        leave(false)
        if api.nvim_get_current_win() ~= source then
          return
        end
        api.nvim_feedkeys(vim.keycode(lhs), "mi", false)
      end)
    end
  end
  api.nvim_create_autocmd("WinLeave", {
    buffer = buf,
    callback = vim.schedule_wrap(function()
      if not menu and s.reader == reader and not reader.draft and api.nvim_get_current_win() ~= win then
        M.close(s)
      end
    end),
  })
end

-- Let the profile's gj/gk motion finish a wrapped line before entering a thread.
local function crosses(s, line, down, motion)
  local anchor = line - (down and 0 or 1)
  if not between(s, line, down) or (anchor > 0 and vim.fn.foldclosed(anchor) ~= -1) then
    return false
  end
  if vim.wo.wrap and (motion == "gj" or motion == "gk") then
    local col = vim.fn.virtcol(".")
    local height = api.nvim_win_text_height(0, {
      start_row = line - 1,
      end_row = line - 1,
      start_vcol = down and col - 1 or 0,
      end_vcol = not down and col or nil,
    })
    return height.all - height.fill == 1
  end
  return true
end

function M.bind(s, buf, ui)
  local keys = s.buffers[buf] and s.buffers[buf].n
  if not keys or keys.j or keys.k then
    return
  end
  api.nvim_buf_call(buf, function()
    for key, desc in pairs(folds) do
      if vim.fn.maparg(key, "n") == "" then
        vim.keymap.set("n", key, function()
          local all = key:match("^z[mMrR]$")
          local handled = (all or vim.fn.foldclosed(".") == -1) and ui.fold(s, key)
          -- Source-wide commands also operate on native folds. Preserve counts and queued keys.
          if all or not handled then
            local count = vim.v.count > 0 and vim.v.count or ""
            api.nvim_feedkeys(count .. key, "ni", false)
          end
        end, { buffer = buf, desc = desc })
        keys[key] = desc
      end
    end
    for key, step in pairs(moves) do
      local down = step == 1
      local plug = down and "<Plug>(ReviewDown)" or "<Plug>(ReviewUp)"
      local desc = down and "Move down through review rows" or "Move up through review rows"
      local old = vim.fn.maparg(key, "n", false, true)
      if not next(old) or (old.buffer == 0 and old.expr == 1 and old.rhs) then
        vim.keymap.set("n", plug, function()
          local _, hunk = between(s, vim.fn.line("."), down)
          enter(s, down, ui, hunk)
        end, { buffer = buf, desc = desc })
        keys[plug] = desc
        vim.keymap.set("n", key, function()
          local motion = old.rhs and api.nvim_eval(old.rhs) or key
          if vim.v.count == 0 and crosses(s, vim.fn.line("."), down, motion) then
            return plug
          end
          return motion
        end, { buffer = buf, expr = true, silent = true, desc = desc })
        keys[key] = desc
      end
    end
  end)
end

function M.jump_deleted(s, line, ui)
  local state = s.diffs[api.nvim_get_current_buf()]
  local hunk = state and state.by_old and state.by_old[line]
  if not hunk then
    return vim.notify("Deleted line unavailable. Press K in Trouble to read the discussion.")
  end
  api.nvim_win_set_cursor(0, { math.max(1, hunk.gap), 0 })
  vim.cmd("normal! zzzv")
  enter(s, true, ui, hunk, line)
end

return M
