local api = vim.api
local diff = require("review.diff")
local hint = require("review.keys").hint
local project = require("review.project")
local sample = require("review.sample")
local ui = require("review.ui")
local store = require("review.store")
local passive = require("review.passive")
local M = { tree = require("review.tree") }
local opts = {}
local active

function M.setup(config)
  opts = config or {}
  passive.setup()
end

function M.current()
  if active and active.ready then
    return active
  end
end

function M.threads()
  local trouble = require("trouble")
  if trouble.is_open("review") then
    return trouble.close("review")
  end
  if not active then
    return passive.open_threads()
  end
  if active.ready then
    trouble.open("review")
  else
    vim.notify("Loading review threads")
  end
end

function M.overview()
  if not active then
    M.toggle(nil, nil, nil, true)
  elseif active.ready then
    require("review.overview").show(active)
  else
    active.show_overview = true
  end
end

function M.peek()
  local s = active and active.buffers[api.nvim_get_current_buf()] and active or passive.current()
  if s and not s.ready then
    vim.notify("Loading review threads")
  elseif not s or not ui.peek(s) then
    vim.notify(s and s.warning or "No review thread on this line")
  end
end

M.filter = M.tree.filter

local function report(s, warning, refreshed)
  if warning then
    vim.notify(warning, vim.log.levels.WARN)
  end
  if store.has_detached(s) then
    vim.notify(
      ("Detached drafts · %s to view · %s copy · %s discard"):format(hint("gt"), hint("ga"), hint("gd")),
      vim.log.levels.WARN
    )
  elseif not warning then
    -- A long PR title can trigger a hit-enter prompt that consumes the next Space.
    local name = s.pr and "PR #" .. s.pr.number or s.demo and "Go review demo" or "branch review"
    if refreshed then
      vim.notify("Refreshed " .. name)
    elseif api.nvim_buf_get_name(0) == "" then
      local threads = vim.o.columns >= 80 and (" · %s threads"):format(hint("gt")) or ""
      vim.notify(("%s · %d files%s"):format(name, vim.tbl_count(s.files), threads))
    end
  end
end

local function keep_positions(s, fresh)
  local keyed, personal = {}, {}
  for _, t in ipairs(s.threads) do
    if t.key then
      keyed[t.key] = t
    elseif t.personal then
      table.insert(personal, t)
    end
  end
  -- Local threads have no server ID. Their order is stable only for the same draft file.
  local unchanged = vim.deep_equal(s.snapshot, fresh.snapshot)
  local index = 0
  for _, t in ipairs(fresh.threads) do
    local old = keyed[t.key]
    if t.personal and unchanged then
      index = index + 1
      old = personal[index]
      if old then
        local first, last = ui.thread_range(old)
        t.line, t.start_line = last, old.start_line and first
      end
    end
    if old and old.state == t.state then
      t.folded = old.folded
    end
  end
end

function M.refresh()
  local s = M.current()
  if not s then
    if not active then
      return passive.refresh()
    end
    return
  end
  if s.syncing or s.draft or s.refreshing then
    return vim.notify("Finish the current draft or review operation before refreshing", vim.log.levels.WARN)
  end
  local fresh =
    { root = s.root, requested = s.requested, local_only = s.local_only, demo = s.demo, threads = {} }
  fresh.require_pr = s.pr ~= nil
  s.refreshing = fresh
  local function failed(message)
    s.refreshing = nil
    if not s.stopped then
      vim.notify("Kept the current review. " .. message, vim.log.levels.WARN)
    end
  end
  local function ready(warning)
    if s.stopped then
      return
    end
    if s.branch ~= fresh.branch or (s.pr and s.pr.id) ~= (fresh.pr and fresh.pr.id) then
      return failed("The branch or PR changed. Reopen review mode with " .. hint("gr") .. ".")
    end
    if fresh.pr and not fresh.threads_loaded then
      return failed(warning or "Could not load all review threads.")
    end
    if s.viewer and fresh.viewer ~= s.viewer then
      return failed("The GitHub account changed. Reopen review mode.")
    end
    local ok, err = pcall(store.open, fresh)
    if not ok then
      return failed(tostring(err))
    end
    keep_positions(s, fresh)
    -- Do not switch review coordinates while the overview still shows an older snapshot.
    if s.overview and not s.overview:load(fresh) then
      s.refreshing = nil
      return
    end
    if s.close_preview then
      s.close_preview()
    end
    ui.clear(s)
    diff.clear(s)
    s.views, s.diffs = {}, {}
    for _, field in ipairs({
      "head",
      "base",
      "pr",
      "viewer",
      "viewed",
      "threads_loaded",
      "threads",
      "files",
      "renames",
      "label",
      "before",
      "snapshot",
      "changes",
    }) do
      s[field] = fresh[field]
    end
    s.refreshing = nil
    for buf in pairs(s.buffers) do
      if api.nvim_buf_is_loaded(buf) then
        ui.draw(s, buf)
      end
    end
    if s.overview and api.nvim_tabpage_is_valid(s.tab) and api.nvim_get_current_tabpage() ~= s.tab then
      api.nvim_win_call(api.nvim_tabpage_get_win(s.tab), function()
        M.tree.update(s)
      end)
    else
      M.tree.update(s)
    end
    ui.threads_changed()
    report(s, warning, true)
  end
  if s.root == sample.root then
    sample.load(fresh)
    ready()
  else
    if s.sample then
      fresh.threads = sample.threads(unpack(s.sample))
    end
    project.load(fresh, ready, failed)
  end
end

function M.toggle_viewed(s, path)
  require("review.github").toggle_viewed(s, path, function(marked)
    M.tree.redraw_marks(s)
    if s.overview then
      s.overview:view_changed(path, marked)
    end
    if not s.overview or api.nvim_get_current_win() ~= s.overview.win then
      vim.notify((marked and "Viewed " or "Unviewed ") .. vim.fn.strtrans(vim.fs.basename(path)))
    end
  end)
end

local function bind(s, buf)
  local keys = s.buffers[buf]
  if keys and keys.source then
    return
  end
  local tree = vim.bo[buf].filetype == "NvimTree"
  local empty = vim.bo[buf].buftype == ""
    and api.nvim_buf_get_name(buf) == ""
    and vim.fs.relpath(s.root, vim.fn.getcwd()) ~= nil
  local source = ui.path(s, buf) ~= nil
  if not source and (keys or not (tree or empty)) then
    return
  end
  -- Neovim can reuse the unnamed startup buffer for the first file.
  keys = keys or { n = {}, x = {} }
  keys.source = source
  s.buffers[buf] = keys
  local function map(key, action, desc, mode)
    mode = mode or "n"
    local lhs = "<leader>g" .. key
    api.nvim_buf_call(buf, function()
      if vim.fn.maparg(lhs, mode) ~= "" then
        return
      end
      vim.keymap.set(mode, lhs, function()
        action(s)
      end, { buffer = buf, desc = desc })
      keys[mode][lhs] = desc
    end)
  end
  if s.pr and (tree or source) then
    map("v", function()
      M.toggle_viewed(s, tree and M.tree.selected(s) or ui.path(s, buf))
    end, "Toggle file viewed on GitHub")
  end
  if not source then
    return
  end
  map("a", ui.comment, "Start a thread, reply or edit a comment")
  map("a", ui.selection, "Start a thread on selected lines", "x")
  map("i", ui.preview, "Preview review image")
  map("x", function(session)
    ui.preview(session, true)
  end, "Open review image externally")
  map("f", ui.fold, "Toggle review discussion (za)")
  if s.pr then
    map("s", require("review.github").submit, "Submit GitHub review")
    map("R", ui.resolve, "Resolve or reopen GitHub thread")
  end
end

local function stop(s)
  if s.syncing then
    vim.notify("Wait for the GitHub review operation to finish", vim.log.levels.WARN)
    return
  end
  if s.draft and api.nvim_buf_is_valid(s.draft) then
    vim.notify("Close the review draft before leaving review mode", vim.log.levels.WARN)
    return
  end
  active, s.stopped = nil, true
  if s.overview then
    require("review.overview").close(s)
  end
  if s.refreshing then
    s.refreshing.stopped = true
    if s.refreshing.job then
      s.refreshing.job:kill("sigterm")
    end
  end
  if package.loaded["trouble.sources.review"] then
    require("trouble").close("review")
  end
  if s.job then
    s.job:kill("sigterm")
  end
  if s.group then
    api.nvim_del_augroup_by_id(s.group)
  end
  ui.clear(s)
  diff.clear(s)
  for buf, keys in pairs(s.buffers) do
    if api.nvim_buf_is_loaded(buf) then
      api.nvim_buf_call(buf, function()
        for _, mode in ipairs({ "n", "x" }) do
          for lhs, desc in pairs(keys[mode]) do
            if vim.fn.maparg(lhs, mode, false, true).desc == desc then
              vim.keymap.del(mode, lhs, { buffer = buf })
            end
          end
        end
      end)
    end
  end
  M.tree.stop(s)
  passive.resume(s)
end

local function start(s, warning)
  store.open(s)
  s.diffs = {}
  s.ready = true
  s.group = api.nvim_create_augroup("ReviewProject", { clear = true })
  require("review.signs").setup(s)
  local function draw(buf)
    if api.nvim_buf_is_loaded(buf) then
      bind(s, buf)
      ui.draw(s, buf)
    end
  end
  for _, win in ipairs(api.nvim_list_wins()) do
    draw(api.nvim_win_get_buf(win))
  end
  api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, {
    group = s.group,
    callback = function(event)
      draw(event.buf)
    end,
  })
  local refreshed = os.time()
  api.nvim_create_autocmd("CursorHold", {
    group = s.group,
    callback = function(event)
      if s.buffers[event.buf] and os.time() - refreshed >= 60 then
        refreshed = os.time()
        draw(event.buf)
      end
    end,
  })
  api.nvim_create_autocmd({ "TextChanged", "BufWritePost" }, {
    group = s.group,
    callback = function(event)
      if s.buffers[event.buf] then
        if s.overview and not s.pr and s.files[ui.path(s, event.buf)] then
          s.overview.reload = true
        end
        if event.event == "TextChanged" then
          draw(event.buf)
        end
      end
    end,
  })
  -- The number gutter can change width after Neovim draws the signs.
  api.nvim_create_autocmd("DiagnosticChanged", {
    group = s.group,
    callback = vim.schedule_wrap(function(event)
      local state = s.diffs[event.buf]
      if
        not s.stopped
        and s.views[event.buf]
        and (next(s.views[event.buf]) or state and state.blocks and next(state.blocks))
      then
        draw(event.buf)
      end
    end),
  })
  local function redraw_windows()
    if not s.stopped then
      local resized = vim.v.event.windows
      if s.reader and resized and #resized == 1 and resized[1] == s.reader.win then
        return
      end
      if s.overview and api.nvim_get_current_tabpage() == s.overview.tab then
        if s.overview.width ~= api.nvim_win_get_width(s.overview.win) then
          s.overview.refresh()
        end
        return
      end
      for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
        draw(api.nvim_win_get_buf(win))
      end
      if s.reader then
        s.reader.resize()
      end
    end
  end
  api.nvim_create_autocmd("WinResized", { group = s.group, callback = redraw_windows })
  api.nvim_create_autocmd("OptionSet", {
    group = s.group,
    pattern = "wrap",
    callback = function()
      local buf = api.nvim_get_current_buf()
      if s.diffs[buf] then
        draw(buf)
      end
    end,
  })
  api.nvim_create_autocmd("User", {
    group = s.group,
    pattern = "ReviewThreadsChanged",
    callback = function()
      if s.overview then
        s.overview.refresh()
      end
    end,
  })
  M.tree.start(s)
  vim.schedule(redraw_windows)
  report(s, warning)
  if s.show_overview then
    require("review.overview").show(s)
  end
end

function M.toggle(base, local_only, demo, show_overview)
  if active then
    stop(active)
    return
  end
  if demo == "go" then
    sample.open()
  end
  local bundled = vim.startswith(api.nvim_buf_get_name(0), sample.root .. "/")
  local root, err
  if bundled then
    root = sample.root
  else
    root, err = project.root()
  end
  if not root then
    vim.notify(err, vim.log.levels.WARN)
    return
  end
  local s = {
    show_overview = show_overview,
    tab = api.nvim_get_current_tabpage(),
    root = root,
    requested = base,
    local_only = local_only or base ~= nil,
    demo = bundled or demo ~= nil,
    buffers = {},
    views = {},
    threads = {},
    folds = vim.tbl_extend(
      "force",
      { unresolved = "open", resolved = "closed", outdated = "closed", pending = "open" },
      opts.folds or {}
    ),
  }
  if bundled then
    sample.load(s)
  elseif demo then
    local path = ui.path(s, 0)
    if not path then
      vim.notify("Open a project file before running :ReviewDemo!", vim.log.levels.WARN)
      return
    end
    s.sample = { path, vim.fn.line("."), api.nvim_buf_line_count(0) }
    s.threads = sample.threads(unpack(s.sample))
  end
  passive.pause(root)
  active = s
  local function failed(message)
    stop(s)
    vim.notify(message, vim.log.levels.ERROR)
  end
  local function ready(warning)
    local ok, failure = pcall(start, s, warning)
    if not ok then
      failed(failure)
    end
  end
  if bundled then
    ready()
    return
  end
  project.load(s, function(warning)
    if api.nvim_get_current_tabpage() ~= s.tab or project.root() ~= s.root then
      stop(s)
      return
    end
    ready(warning)
  end, failed)
end

return M
