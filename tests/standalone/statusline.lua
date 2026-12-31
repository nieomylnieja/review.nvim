local t = require("helpers")
local api = vim.api

local source = t.demo()
local dir = vim.fn.expand("%:p:h")

local function check(keys, laststatus)
  vim.o.laststatus = laststatus
  vim.fn.search("idleTimeout", "cw")
  t.key(keys)
  local win = api.nvim_get_current_win()
  local label = ("%s with laststatus=%d"):format(keys, laststatus)
  assert(api.nvim_win_get_config(win).relative ~= "", label .. " did not open a float")
  local height = vim.fn.getwininfo(win)[1].status_height
  assert(height == 0, label .. " covers a source line with a statusline")
  -- Statusline plugins find the Git branch from the directory of the current buffer.
  assert(vim.startswith(dir, vim.fn.expand("%:p:h")), label .. " hides the project directory")
  assert(not vim.startswith(vim.fn.bufname(), "/"), label .. " shows an absolute path")
  if laststatus == 3 then
    assert(vim.wo[win].statusline == "source", label .. " does not keep the source statusline")
  end
  t.key("q")
  t.wait_for(function()
    return api.nvim_get_current_buf() == source
  end, label .. " did not close")
end

-- A window-local value also covers plugins that set one per window.
api.nvim_set_option_value("statusline", "source", { scope = "local", win = 0 })
for _, laststatus in ipairs({ 2, 3 }) do
  for _, keys in ipairs({ "j", "<Space>gp", "<Space>ga<Esc>" }) do
    check(keys, laststatus)
  end
end
