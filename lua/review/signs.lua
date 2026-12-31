local api = vim.api
local M = {}
local ns = api.nvim_create_namespace("review.signs")
local column = "auto:1-2"
local groups = { "ReviewResolved", "ReviewOpen", "ReviewPending" }

M.file_marks = {
  VIEWED = { "✓", "ReviewTreeAdded" },
  DISMISSED = { "↻", "ReviewTreeChanged" },
}

local function rank(thread)
  for _, comment in ipairs(thread.comments) do
    if comment.pending then
      return 3
    end
  end
  return thread.state == "unresolved" and 2 or 1
end

function M.group(thread, previous)
  local level = rank(thread)
  return groups[previous and math.max(level, vim.fn.index(groups, previous) + 1) or level]
end

function M.visible(s, buf, t)
  return t.buf == buf
    and (t.side ~= "LEFT" or buf == s.deleted_buf)
    and not t.unavailable
    and (not s.passive or rank(t) > 1)
end

local function restore(s, win)
  if
    api.nvim_win_is_valid(win)
    and api.nvim_win_get_buf(win) == s.columns[win]
    and vim.wo[win].signcolumn == column
  then
    vim.wo[win][0].signcolumn = "yes"
  end
  s.columns[win] = nil
end

-- Expand the profile's single slot only when two signs share a line.
local function resize(s, buf, enabled)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if enabled and vim.wo[win].signcolumn == "yes" then
      s.columns[win] = buf
      vim.wo[win][0].signcolumn = column
    elseif not enabled and s.columns[win] == buf then
      restore(s, win)
    end
  end
end

function M.setup(s)
  s.columns = {}
  -- Neovim caches window-local options for a buffer before BufWinLeave.
  api.nvim_create_autocmd("BufLeave", {
    group = s.group,
    callback = function(event)
      local win = api.nvim_get_current_win()
      if s.columns[win] == event.buf then
        restore(s, win)
      end
    end,
  })
  api.nvim_create_autocmd("WinLeave", {
    group = s.group,
    callback = function(event)
      if s.buffers[event.buf] and #api.nvim_buf_get_extmarks(event.buf, ns, 0, -1, { limit = 1 }) > 0 then
        resize(s, event.buf, true)
      end
    end,
  })
  api.nvim_create_autocmd("WinNew", {
    group = s.group,
    callback = function(event)
      local win = api.nvim_get_current_win()
      if vim.wo[win].signcolumn == column and vim.tbl_contains(s.columns, event.buf) then
        s.columns[win] = event.buf
      end
    end,
  })
end

function M.draw(s, buf, position)
  local lines = {}
  local count = api.nvim_buf_line_count(buf)
  for _, t in ipairs(s.threads) do
    if M.visible(s, buf, t) then
      local last = position(t)
      if last <= count then
        local line = t.start_line or last
        lines[line] = math.max(lines[line] or 0, rank(t))
      end
    end
  end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for line, level in pairs(lines) do
    api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
      sign_text = "",
      sign_hl_group = groups[level],
      priority = 5,
    })
  end
  resize(s, buf, next(lines) ~= nil)
end

function M.clear(s)
  for win in pairs(s.columns or {}) do
    restore(s, win)
  end
  for buf in pairs(s.buffers) do
    if api.nvim_buf_is_loaded(buf) then
      api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end
end

return M
