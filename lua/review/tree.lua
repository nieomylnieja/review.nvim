local api = vim.api
local project = require("review.project")
local signs = require("review.signs")
local ns = api.nvim_create_namespace("review.tree")
local M = {}
local active, subscribed

function M.filter(path)
  local s = active
  return s ~= nil and s.filtered and vim.startswith(path, s.root .. "/") and not s.visible[path]
end

local function status(node)
  if not active or not node or node.nodes then
    return
  end
  local file = active.paths[node.absolute_path]
  local change = file and active.files[file]
  -- NvimTree fills fs_stat when a local file replaces a deleted entry.
  if change ~= "D" or not node.fs_stat then
    return change, file
  end
end

function M.highlight_group(node)
  local change = status(node)
  if change == "A" then
    return "ReviewTreeAdded"
  elseif change == "D" then
    return "ReviewTreeDeleted"
  elseif change then
    return "ReviewFile"
  end
end

local icons = {
  A = { "", "GitSignsAdd" },
  D = { "", "GitSignsDelete" },
  M = { "", "ReviewTreeChanged" },
  R = { "", "ReviewTreeRenamed" },
}

local function status_icon(buf, row, change, state)
  -- File rows reserve two spaces for NvimTree's folder arrow at every depth.
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
  local first = line and line:find("%S")
  if first and first >= 3 then
    local mark = signs.file_marks[state]
    api.nvim_buf_set_extmark(buf, ns, row - 1, first - 3, {
      sign_text = mark and mark[1],
      sign_hl_group = mark and mark[2],
      virt_text = { icons[change] or icons.M },
      virt_text_pos = "overlay",
      hl_mode = "combine",
    })
  end
end

local function deleted_node(explorer, parent, path, folder)
  local args = { explorer = explorer, parent = parent, absolute_path = path, name = vim.fs.basename(path) }
  if not folder then
    return require("nvim-tree.node.file")(args)
  end
  -- The regular directory constructor starts a filesystem watcher. The
  -- directory exists only in the base revision, so initialize the base node.
  local dir = setmetatable({}, require("nvim-tree.node.directory"))
  require("nvim-tree.node").new(dir, args)
  dir.api_node_class = require("nvim-tree.api").DirectoryNode
  dir.type, dir.nodes, dir.open, dir.has_children = "directory", {}, true, true
  return dir
end

local function detach(s)
  for parent in pairs(s.deleted_parents or {}) do
    parent.nodes = vim.tbl_filter(function(node)
      return not node.review_deleted or node.fs_stat ~= nil
    end, parent.nodes)
  end
  -- Reloading a branch can discard its nodes while the review stays open.
  s.deleted_parents = setmetatable({}, { __mode = "k" })
end

-- The first decorator runs before NvimTree snapshots its nodes. Insert the
-- missing children here so rendering, navigation and sorting use the same list.
function M.prepare()
  local s = active
  if not s or not next(s.deleted) then
    return
  end
  local explorer = require("nvim-tree.core").get_explorer()
  if api.nvim_get_current_tabpage() ~= s.tab then
    detach(s)
    return
  end
  if not explorer or not s.deleted[explorer.absolute_path] then
    return
  end
  local filters = explorer.filters:prepare()
  local function merge(parent)
    local missing = s.deleted[parent.absolute_path]
    if not missing or not parent.open then
      return
    end
    local existing = {}
    for _, node in ipairs(parent.nodes) do
      existing[node.absolute_path] = node
    end
    local changed = false
    for path in pairs(missing) do
      local node = existing[path]
      if
        not node
        and not explorer.filters:should_filter(path, nil, filters)
        and not vim.uv.fs_lstat(path)
      then
        node = deleted_node(explorer, parent, path, s.deleted[path])
        node.review_deleted = true
        table.insert(parent.nodes, node)
        s.deleted_parents[parent] = true
        changed = true
      end
      if node and node.nodes then
        merge(node)
      end
    end
    if changed then
      explorer.sorters:sort(parent.nodes)
      explorer.live_filter:apply_filter(parent)
    end
  end
  merge(explorer)
end

local function label(s)
  local win = s.tree_win
  if not win or not api.nvim_win_is_valid(win) or not s.in_tree then
    return
  end
  local name = s.demo and "Sample" or s.pr and ("PR #" .. s.pr.number) or s.branch
  local title = (" %s  ·  %d files"):format(name, vim.tbl_count(s.files))
  local hint = s.filtered and " U all " or " U filter "
  if api.nvim_strwidth(title .. hint) >= api.nvim_win_get_width(win) then
    title = " " .. name
  end
  vim.wo[win].winbar = "%<" .. title:gsub("%%", "%%%%") .. "%=" .. hint
end

local function rendered(event)
  local s = active
  local win, buf = event.winnr, event.bufnr
  if not s or not win or not api.nvim_win_is_valid(win) or api.nvim_win_get_tabpage(win) ~= s.tab then
    return
  end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local core = require("nvim-tree.core")
  local explorer = core.get_explorer()
  local root = explorer.absolute_path
  if win ~= s.tree_win then
    s.tree_win, s.winbar = win, vim.wo[win].winbar
  end
  s.in_tree = root == s.root or vim.startswith(root, s.root .. "/")
  if not s.in_tree then
    vim.wo[win].winbar = s.winbar
    return
  end
  label(s)
  for row, node in pairs(explorer:get_nodes_by_line(core.get_nodes_starting_line())) do
    local change, file = status(node)
    if change then
      status_icon(buf, row, change, s.viewed and s.viewed[file])
    end
  end
end

function M.redraw_marks(s)
  local win = s.tree_win
  if s == active and win and api.nvim_win_is_valid(win) then
    local buf = api.nvim_win_get_buf(win)
    if require("nvim-tree.api").tree.is_tree_buf(buf) then
      api.nvim_win_call(win, function()
        rendered({ winnr = win, bufnr = buf })
      end)
    end
  end
end

function M.selected(s)
  if s == active and s.tree_win == api.nvim_get_current_win() then
    local _, path = status(require("nvim-tree.api").tree.get_node_under_cursor())
    return path
  end
end

function M.show_deleted(s, file, win, opts)
  local contents = project.before(s, file)
  if not contents or contents:find("\0", 1, true) then
    return vim.notify(
      contents and "Cannot preview a binary file" or "The original file is unavailable locally",
      vim.log.levels.WARN
    )
  end
  local origin = api.nvim_get_current_win()
  if s.close_preview then
    s.close_preview()
  end
  win = win or vim.fn.win_getid(vim.fn.winnr("#"))
  local reuse = win ~= 0
    and win ~= origin
    and api.nvim_win_is_valid(win)
    and vim.bo[api.nvim_win_get_buf(win)].buftype == ""
  local split = not reuse or (opts and (opts.split or opts.vsplit))
  local buf = api.nvim_create_buf(true, true)
  local lines = vim.split(contents:gsub("\r\n", "\n"), "\n", { plain = true })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  api.nvim_buf_set_name(buf, "review://deleted/" .. buf .. "/" .. file)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
  s.deleted_buf, s.deleted_path = buf, file
  if split then
    win = api.nvim_open_win(
      buf,
      true,
      { split = opts and opts.split and "below" or "right", win = reuse and win or origin }
    )
  end
  api.nvim_set_current_win(win)
  local source, view = api.nvim_win_get_buf(win), vim.fn.winsaveview()
  if not split then
    api.nvim_win_set_buf(win, buf)
  end
  vim.bo[buf].filetype = vim.filetype.match({ filename = file, buf = buf }) or ""
  api.nvim_buf_set_extmark(
    buf,
    ns,
    0,
    0,
    { end_row = #lines, hl_group = "ReviewDiffDelete", hl_eol = true, priority = 15 }
  )
  local function close()
    if not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf then
      return
    end
    if not split and api.nvim_buf_is_valid(source) then
      api.nvim_win_set_buf(win, source)
      api.nvim_win_call(win, function()
        vim.fn.winrestview(view)
      end)
    else
      api.nvim_buf_delete(buf, { force = true })
    end
  end
  s.close_preview = close
  api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      s.close_preview = nil
      s.deleted_buf, s.deleted_path = nil, nil
    end,
  })
  vim.keymap.set("n", "q", function()
    close()
    if api.nvim_win_is_valid(origin) then
      api.nvim_set_current_win(origin)
    end
  end, { buffer = buf, desc = "Return to the review list" })
  return true
end

function M.open_deleted(opts)
  local s = active
  if s and s.tree_win == api.nvim_get_current_win() then
    local change, file = status(require("nvim-tree.api").tree.get_node_under_cursor())
    if change == "D" then
      M.show_deleted(s, file, nil, opts)
      if opts and opts.focus_tree and api.nvim_win_is_valid(s.tree_win) then
        api.nvim_set_current_win(s.tree_win)
      end
      return true
    end
  end
end

local function refresh(s)
  if s ~= active or api.nvim_get_current_tabpage() ~= s.tab then
    return
  end
  local tree = require("nvim-tree.api").tree
  tree.reload()
  if not tree.is_visible() then
    return
  end
  if s.in_tree and next(s.files) then
    tree.expand_all(tree.get_nodes(), {
      expand_until = function(count, node)
        return count < 150 and s.visible[node.absolute_path]
      end,
    })
  end
end

function M.toggle_filter()
  local s = active
  if s and s.in_tree and next(s.files) and s.tree_win == api.nvim_get_current_win() then
    s.filtered = not s.filtered
    refresh(s)
  end
end

-- NvimTree accepts one function or a list of patterns, and a review needs the function.
local function matcher(custom)
  if type(custom) == "function" then
    return custom
  end
  return function(path)
    local name, relative = vim.fs.basename(path), vim.fn.fnamemodify(path, ":.")
    return vim.iter(custom or {}):any(function(pattern)
      return pattern == "*." .. vim.fn.fnamemodify(name, ":e")
        or vim.fn.match(relative, pattern) ~= -1
        or vim.fn.match(name, pattern) ~= -1
    end)
  end
end

-- Send every key that opens a file through open_deleted, whichever keys the user chose.
local function bind(buf)
  local tree = require("nvim-tree.api")
  local open = tree.node.open
  local actions = {}
  for name, opts in pairs({
    edit = {},
    drop = {},
    no_window_picker = {},
    replace_tree_buffer = {},
    tab = {},
    tab_drop = {},
    preview = { focus_tree = true },
    preview_no_picker = { focus_tree = true },
    vertical = { vsplit = true },
    vertical_no_picker = { vsplit = true },
    horizontal = { split = true },
    horizontal_no_picker = { split = true },
  }) do
    if open[name] then
      actions[open[name]] = opts
    end
  end
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, desc = desc, silent = true, nowait = true })
  end
  local filter = { callback = nil, free = true }
  for _, key in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
    local action, opts = key.callback, actions[key.callback]
    if opts then
      map(key.lhs, function()
        if not M.open_deleted(opts) then
          action()
        end
      end, key.desc)
    elseif key.lhs == "U" then
      filter = { callback = action, free = action == tree.tree.toggle_custom_filter }
    end
  end
  if filter.free then
    map("U", function()
      if active then
        M.toggle_filter()
      elseif filter.callback then
        filter.callback()
      end
    end, "Toggle changed files in a review")
  end
end

-- Add the review features to the options for require("nvim-tree").setup().
function M.extend(opts)
  opts = opts or {}
  local tree = require("nvim-tree.api")
  local Review = tree.Decorator:extend()
  function Review:new()
    self.enabled = true
    self.highlight_range = "name"
    M.prepare()
  end
  function Review:highlight_group(node)
    return M.highlight_group(node)
  end
  local decorators = opts.renderer and opts.renderer.decorators
    or { "Git", "Open", "Hidden", "Modified", "Bookmark", "Diagnostics", "Copied", "Cut" }
  local hidden = matcher(opts.filters and opts.filters.custom)
  local attach = type(opts.on_attach) == "function" and opts.on_attach
    or tree.config.mappings.default_on_attach
  return vim.tbl_extend("force", opts, {
    -- prepare() must run before NvimTree copies its nodes for the other decorators.
    renderer = vim.tbl_extend("force", opts.renderer or {}, {
      decorators = vim.list_extend({ Review }, decorators),
    }),
    filters = vim.tbl_extend("force", opts.filters or {}, {
      custom = function(path)
        return M.filter(path) or hidden(path)
      end,
    }),
    on_attach = function(buf)
      attach(buf)
      bind(buf)
    end,
  })
end

function M.update(s)
  detach(s)
  s.paths, s.visible, s.deleted = {}, {}, {}
  for file, change in pairs(s.files) do
    local path = s.root .. "/" .. file
    s.paths[path] = file
    while path ~= s.root do
      local parent = vim.fs.dirname(path)
      if change == "D" then
        s.deleted[parent] = s.deleted[parent] or {}
        if s.deleted[parent][path] then
          break
        end
        s.deleted[parent][path] = true
      elseif s.visible[path] then
        break
      end
      s.visible[path] = true
      path = parent
    end
  end
  refresh(s)
end

function M.start(s)
  s.filtered = false
  active = s
  api.nvim_create_autocmd("WinResized", {
    group = s.group,
    callback = function()
      label(s)
    end,
  })
  if not subscribed then
    local events = require("nvim-tree.api").events
    events.subscribe(events.Event.TreeRendered, rendered)
    subscribed = true
  end
  api.nvim_create_autocmd("BufWinEnter", {
    group = s.group,
    pattern = "NvimTree_*",
    callback = vim.schedule_wrap(function()
      refresh(s)
    end),
  })
  M.update(s)
end

function M.stop(s)
  if active ~= s then
    return
  end
  active = nil
  detach(s)
  if s.close_preview then
    s.close_preview()
  end
  local tree = require("nvim-tree.api").tree
  if s.tree_win and api.nvim_win_is_valid(s.tree_win) then
    local buf = api.nvim_win_get_buf(s.tree_win)
    if tree.is_tree_buf(buf) then
      vim.wo[s.tree_win].winbar = s.winbar
      api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end
  tree.reload()
end

return M
