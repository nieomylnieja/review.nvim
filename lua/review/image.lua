local api = vim.api
local hint = require("review.keys").hint
local M = {}
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")

function M.find(line, personal)
  local alt, target = line:match("!%[([^%]]*)%]%(([^%)]+)%)")
  if not target then
    target = line:match([=[<img.-src=["'](https://[^"']+)["']]=])
  end
  if not target then
    return
  end
  if target == "session-expired.png" then
    target = root .. "/assets/" .. target
  elseif not (personal and target:match("^/")) and not target:match("^https://[^%s]+$") then
    return
  end
  return { name = alt and alt ~= "" and alt or "image", target = target }
end

-- Give md-render ordinary links in place of attachments. Only K or <leader>gi
-- should load an image, and examples inside inline code must stay literal.
function M.markdown(line, images, personal)
  if not line:find("![", 1, true) and not line:find("<img", 1, true) then
    return line
  end
  local ts = vim.treesitter
  local root_node = ts.get_string_parser(line, "markdown_inline"):parse()[1]:root()
  local query = ts.query.parse("markdown_inline", "[(image) (html_tag)] @image")
  local pieces, start = {}, 1
  for _, node in query:iter_captures(root_node, line) do
    local _, first, _, last = node:range()
    local text = ts.get_node_text(node, line)
    if first >= start - 1 and (node:type() == "image" or text:match("^<img%s")) then
      table.insert(pieces, line:sub(start, first))
      local item = M.find(text, personal)
      if item then
        table.insert(images, item)
        table.insert(pieces, ("[▧ %s](review-image:%d)"):format(item.name, #images))
      else
        table.insert(pieces, "`" .. text .. "`")
      end
      start = last + 1
    end
  end
  table.insert(pieces, line:sub(start))
  return table.concat(pieces)
end

local function preview(target)
  if not vim.env.WEZTERM_PANE or not api.nvim_ui_send then
    vim.notify(
      "Preview needs Neovim in WezTerm. Use " .. hint("gx") .. " to open the image.",
      vim.log.levels.WARN
    )
    return
  end
  -- Match the profile's rounded ToggleTerm float, with room for the border on small screens.
  local width = math.min(vim.o.columns - 2, math.max(80, vim.o.columns - 20))
  local height = math.min(vim.o.lines - 4, math.max(20, vim.o.lines - 10))
  if width < 8 or height < 4 then
    vim.notify("Window too small for an image preview", vim.log.levels.WARN)
    return
  end
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  api.nvim_buf_set_lines(buf, 0, -1, false, { " Loading image…" })
  vim.bo[buf].modifiable = false
  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2) - 1,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " Review image ",
    footer = " Esc or q to close ",
    footer_pos = "center",
  })
  vim.wo[win].winhighlight = "NormalFloat:Normal,FloatBorder:Normal"
  local function close()
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then
      api.nvim_win_close(win, true)
    end
  end
  for _, key in ipairs({ "q", "<Esc>", "K" }) do
    vim.keymap.set("n", key, close, { buffer = buf, nowait = true })
  end
  api.nvim_create_autocmd({ "WinLeave", "VimResized" }, { buffer = buf, callback = vim.schedule_wrap(close) })

  local cols, rows = width - 2, height - 2
  local function show(result)
    if not api.nvim_buf_is_valid(buf) or api.nvim_get_current_win() ~= win then
      return
    end
    if result.code ~= 0 or result.stdout == "" then
      close()
      vim.notify("Could not preview the image. Use " .. hint("gx") .. " to open it.", vim.log.levels.WARN)
      return
    end
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
    vim.bo[buf].modifiable = false
    vim.cmd.redraw()
    -- WezTerm uses one-based coordinates. Skip the border and one cell of padding.
    local pos = api.nvim_win_get_position(win)
    local cursor = ("\0277\027[%d;%dH"):format(pos[1] + 3, pos[2] + 3)
    local size = ("width=%d;height=%d;preserveAspectRatio=0"):format(cols, rows)
    local image = "\027]1337;File=inline=1;doNotMoveCursor=1;"
      .. size
      .. ":"
      .. vim.base64.encode(result.stdout)
    api.nvim_ui_send(cursor .. image .. "\027\\\0278")
  end
  local cmd =
    { "bash", "--noprofile", "--norc", root .. "/preview.bash", target, tostring(cols), tostring(rows) }
  local job = vim.system(cmd, {}, vim.schedule_wrap(show))
  api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      if not job:is_closing() then
        job:kill("sigterm")
      end
      -- Neovim cannot track the image cells when it decides what to repaint.
      vim.schedule(function()
        vim.cmd("redraw!")
      end)
    end,
  })
end

function M.open(attachment, external)
  local target = attachment.target
  if target:sub(1, 1) == "/" and vim.fn.filereadable(target) == 0 then
    vim.notify("Image not found. " .. target, vim.log.levels.WARN)
  elseif external then
    local _, err = vim.ui.open(target)
    if err then
      vim.notify(err, vim.log.levels.ERROR)
    end
  else
    preview(target)
  end
end

return M
