local api = vim.api
local project = require("review.project")
local sample = require("review.sample")
local signs = require("review.signs")
local ui = require("review.ui")
local M = {}
local projects = {}
local paused, previous
local listed

-- Gitsigns already watches HEAD, including the per-worktree Git directory.
local function identity(buf)
  if not api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  if vim.startswith(api.nvim_buf_get_name(buf), sample.root .. "/") then
    return sample.root, "demo"
  end
  local info = vim.b[buf].gitsigns_status_dict
  if info and info.root and info.head then
    return info.root, info.head
  end
end

function M.current()
  local root = identity(api.nvim_get_current_buf())
  return projects[root]
end

local function discard(s)
  s.stopped = true
  if listed == s then
    listed = nil
    require("trouble").close("review")
  end
  if s.loading then
    s.loading.stopped = true
    if s.loading.job then
      s.loading.job:kill("sigterm")
    end
  end
  if s.group then
    api.nvim_del_augroup_by_id(s.group)
    ui.clear(s)
  end
  projects[s.root] = nil
end

function M.draw(s, buf)
  if not s.stopped and api.nvim_buf_is_loaded(buf) and s.files[ui.path(s, buf)] then
    s.buffers[buf] = true
    ui.draw(s, buf)
  end
end

local function ready(s)
  s.files = {}
  for _, t in ipairs(s.threads) do
    s.files[t.path] = true
    t.mark, t.range, t.buf = nil, nil, nil
  end
  s.ready = true
  if not next(s.files) then
    return
  end
  s.group = api.nvim_create_augroup("ReviewSigns" .. vim.fn.sha256(s.root), { clear = true })
  signs.setup(s)
  for _, buf in ipairs(api.nvim_list_bufs()) do
    local root, branch = identity(buf)
    if root == s.root and branch == s.branch then
      M.draw(s, buf)
    end
  end
end

local function session(root, branch)
  local s = {
    root = root,
    branch = branch,
    demo = root == sample.root,
    passive = true,
    buffers = {},
    views = {},
    threads = {},
  }
  projects[root] = s
  return s
end

local function load(s, manual)
  -- Keep the displayed threads and their anchors until both GitHub and local drafts load.
  local fresh = { root = s.root, branch = s.branch, demo = s.demo, threads = {} }
  s.loading = fresh
  local function loaded(warning)
    s.loading = nil
    local ok, err = pcall(require("review.store").open, fresh)
    if not ok then
      warning = "Cannot load review drafts. " .. tostring(err)
    end
    if warning and s.ready then
      return vim.notify("Kept the current comments. " .. warning, vim.log.levels.WARN)
    end
    if s.group then
      api.nvim_del_augroup_by_id(s.group)
      s.group = nil
      ui.clear(s)
      s.buffers, s.views = {}, {}
    end
    s.pr, s.threads, s.warning = fresh.pr, fresh.threads, warning
    ready(s)
    if listed == s then
      ui.threads_changed()
    end
    if manual or not ok then
      vim.notify(
        warning or "Refreshed review comments",
        warning and vim.log.levels.WARN or vim.log.levels.INFO
      )
    end
    if s.on_ready then
      s.on_ready()
      s.on_ready = nil
    end
  end
  if s.demo then
    sample.load(fresh)
    loaded()
  else
    project.load_signs(fresh, loaded)
  end
end

local function ensure(root, branch, manual)
  local s = projects[root]
  if s and s.branch ~= branch then
    discard(s)
    s = nil
  end
  if not s then
    s = session(root, branch)
    load(s, manual)
  elseif manual and not s.loading then
    load(s, true)
  end
  return s
end

local function attach(buf)
  local root, branch = identity(buf)
  if root and root ~= paused then
    local s = ensure(root, branch)
    if s.ready then
      M.draw(s, buf)
    end
  end
end

-- Trouble changes the current buffer when it opens. Keep the originating worktree.
function M.listed()
  return listed
end

local function context(manual)
  local root, branch = identity(api.nvim_get_current_buf())
  if not root then
    local err
    root, err = project.root()
    if not root then
      return vim.notify(err, vim.log.levels.WARN)
    end
    branch = project.branch(root)
  end
  return ensure(root, branch, manual)
end

function M.refresh()
  if listed and vim.bo.filetype == "trouble" then
    local branch = listed.demo and listed.branch or project.branch(listed.root)
    return ensure(listed.root, branch, true)
  end
  context(true)
end

function M.open_threads()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local s = context()
  if not s then
    return
  end
  local function open()
    if api.nvim_get_current_win() ~= win or api.nvim_get_current_buf() ~= buf then
      return
    end
    if #s.threads == 0 then
      return vim.notify(s.warning or "No review threads in this worktree")
    end
    listed = s
    require("trouble").open("review")
  end
  if s.ready then
    open()
  else
    s.on_ready = open
  end
end

function M.setup()
  local group = api.nvim_create_augroup("ReviewBackground", { clear = true })
  api.nvim_create_autocmd("User", {
    pattern = "GitSignsUpdate",
    group = group,
    callback = function(event)
      if event.data and event.data.buffer then
        attach(event.data.buffer)
      end
    end,
  })
  api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, {
    group = group,
    callback = function(event)
      attach(event.buf)
    end,
  })
  attach(api.nvim_get_current_buf())
end

function M.pause(root)
  if listed then
    listed = nil
    require("trouble").close("review")
  end
  paused = root
  previous = projects[root]
  if previous then
    discard(previous)
  end
end

function M.resume(review)
  -- Keep the just-reviewed snapshot, including local replies. Never leave
  -- :ReviewDemo! sample comments in the user's own worktree.
  if not review.ready or (review.demo and review.root ~= sample.root) then
    review = previous
  end
  paused, previous = nil, nil
  if review and review.ready then
    local s = session(review.root, review.branch or "demo")
    s.pr, s.threads, s.warning = review.pr, review.threads, review.warning
    ready(s)
  end
end

return M
