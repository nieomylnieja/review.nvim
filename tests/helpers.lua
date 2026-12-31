local api = vim.api
local M = {}

function M.key(keys)
  api.nvim_feedkeys(vim.keycode(keys), "xt", false)
end

function M.wait_for(fn, message)
  assert(vim.wait(10000, fn, 20), message)
end

function M.text(buf)
  return table.concat(api.nvim_buf_get_lines(buf or 0, 0, -1, false), "\n")
end

-- Join the text of every inline thread and deleted row in a buffer.
function M.overlay(buf)
  local parts = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    for _, row in ipairs(mark[4].virt_lines or {}) do
      for _, chunk in ipairs(row) do
        table.insert(parts, chunk[1])
      end
      table.insert(parts, "\n")
    end
  end
  return table.concat(parts)
end

-- Count the rows of the discussion below the cursor line that the window cuts off.
function M.cut_rows(win)
  return api.nvim_win_call(win, function()
    local line, rows = vim.fn.line("."), 0
    local marks = api.nvim_buf_get_extmarks(0, -1, { line - 1, 0 }, { line - 1, -1 }, { details = true })
    for _, mark in ipairs(marks) do
      if not mark[4].virt_lines_above then
        rows = rows + #(mark[4].virt_lines or {})
      end
    end
    return math.max(0, vim.fn.winline() + rows - api.nvim_win_get_height(win))
  end)
end

function M.has_highlight(buf, group)
  return vim.iter(api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })):any(function(mark)
    return mark[4].hl_group == group or mark[4].line_hl_group == group
  end)
end

function M.demo()
  vim.cmd("ReviewDemo")
  M.wait_for(require("review").current, "The demo did not start")
  return api.nvim_get_current_buf()
end

return M
