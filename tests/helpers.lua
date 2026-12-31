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
