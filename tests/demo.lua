local api = vim.api
assert(#api.nvim_list_uis() == 0 and vim.env.MYVIMRC)
local root = vim.fn.expand("~/.dotfiles")
assert(vim.fn.getcwd() == root, "Run this profile test from ~/.dotfiles")
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.o.columns, vim.o.lines = 150, 45
local path = "config/nvim/lua/user/colors/theme.lua"
do
  assert(api.nvim_buf_get_name(0) == "")
  vim.cmd("Review HEAD")
  assert(vim.fn.maparg(" gu", "n") ~= "" and vim.fn.maparg(" gt", "n") ~= "")
  assert(vim.fn.maparg(" ga", "n") == "")
  vim.cmd.edit(path)
  assert(vim.fn.maparg(" ga", "n") ~= "" and vim.fn.maparg(" gu", "n") ~= "", "Missing first file bindings")
  vim.cmd("Review")
  assert(vim.fn.maparg(" gu", "n") ~= "" and vim.fn.maparg(" gt", "n") ~= "")
  print("PASS: fileless startup, first file actions and cleanup")
end
local buf, win, tab = api.nvim_get_current_buf(), api.nvim_get_current_win(), api.nvim_get_current_tabpage()
local function key(keys)
  api.nvim_feedkeys(vim.keycode(keys), "xt", false)
end
local function wait_for(fn, message)
  assert(vim.wait(10000, fn, 50), message)
end
local function discussions(needle)
  key(" gt")
  wait_for(function()
    return vim.bo.filetype == "trouble" and vim.fn.search(needle, "cw") > 0
  end, "Missing Trouble review row for " .. needle)
  return require("trouble").get_items("review")
end

local function leave_panel(keys)
  local panel = api.nvim_get_current_win()
  key(keys)
  wait_for(function()
    return api.nvim_get_current_win() ~= panel
  end, "Trouble did not switch windows after " .. keys)
end

local function choose(keys, action)
  key(keys .. " ga")
  wait_for(function()
    return vim.bo.filetype == "DressingSelect"
  end, "Expected the comment menu")
  assert(vim.fn.getline(1):find("Edit") and vim.fn.getline(2):find("Reply"))
  assert(api.nvim_win_get_config(0).height == 2, "Expected a compact comment menu")
  key(action == "edit" and "1" or action == "reply" and "2" or "<Esc>")
  wait_for(function()
    if action == "cancel" then
      return vim.bo.filetype == "" and vim.bo.buftype == "nofile"
    end
    return vim.bo.buftype == "acwrite"
  end, "The comment menu did not return to the reader or editor")
  if action ~= "cancel" then
    key("<Esc>")
  end
end
local function delete_pending(keys, cancel)
  local source = api.nvim_get_current_win()
  key(keys)
  local reader, row = api.nvim_get_current_win(), vim.fn.line(".")
  assert(vim.fn.maparg(" gd", "n", false, true).desc == "Delete pending comment", "Missing Space g d")
  key(" gd")
  wait_for(function()
    return vim.bo.filetype == "DressingSelect"
  end, "Expected confirmation for the selected draft")
  assert(vim.fn.getline(1):find("Delete") and vim.fn.getline(2):find("Cancel"))
  key(cancel and "<Esc>" or "1")
  wait_for(function()
    return api.nvim_get_current_win() == (cancel and reader or source)
  end, "Deletion returned to the wrong window")
  if cancel then
    assert(vim.fn.line(".") == row, "Cancelling deletion moved the cursor")
    key("q")
  end
end
local function text()
  return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end
local function overlay(target)
  local ns = api.nvim_get_namespaces()["review.threads"]
  return ns and vim.inspect(api.nvim_buf_get_extmarks(target or buf, ns, 0, -1, { details = true })) or ""
end
local function diff(target)
  local ns = api.nvim_get_namespaces()["review.diff"]
  local added, removed, old_text, new_text, numbers = {}, {}, {}, {}, {}
  local syntax = {}
  for _, mark in ipairs(ns and api.nvim_buf_get_extmarks(target, ns, 0, -1, { details = true }) or {}) do
    local info = mark[4]
    if info.hl_group == "ReviewDiffAdd" then
      for line = mark[2] + 1, info.end_row do
        added[line] = true
      end
    elseif info.hl_group == "ReviewDiffAddText" then
      assert(info.end_row == mark[2] and info.end_col > mark[3])
      local part = api.nvim_buf_get_text(target, mark[2], mark[3], info.end_row, info.end_col, {})[1]
      table.insert(new_text, { mark[2] + 1, part })
    end
    for _, row in ipairs(info.virt_lines or {}) do
      local gutter = table.remove(row, 1)
      assert(info.virt_lines_leftcol and gutter[2] == "ReviewDiffDeleteNr", "Missing original line number")
      assert(gutter[1]:match("^ *%d+ $"), "Malformed original line number")
      table.insert(numbers, gutter[1])
      local pieces = {}
      local previous
      for _, chunk in ipairs(row) do
        local groups = type(chunk[2]) == "table" and chunk[2] or { chunk[2] }
        local background = groups[#groups]
        for _, name in ipairs(groups) do
          if name:sub(1, 1) == "@" then
            syntax[name] = (syntax[name] or "") .. chunk[1]
          end
        end
        if background == "ReviewDiffDeleteText" then
          if previous == background then
            old_text[#old_text] = old_text[#old_text] .. chunk[1]
          else
            table.insert(old_text, chunk[1])
          end
        else
          assert(background == "ReviewDiffDelete")
        end
        previous = background
        table.insert(pieces, chunk[1])
      end
      assert(row[#row][2] == "ReviewDiffDelete")
      table.insert(removed, { mark[2] + (info.virt_lines_above and 0 or 1), table.concat(pieces) })
    end
  end
  return {
    added = added,
    removed = removed,
    old_text = old_text,
    new_text = new_text,
    numbers = numbers,
    syntax = syntax,
  }
end
local function check_diff_color(win, col, char, group)
  local pos = vim.fn.screenpos(win, vim.fn.line("."), col)
  local cell = api.nvim__inspect_cell(1, pos.row - 1, pos.col - 1)
  assert(cell[1] == char, vim.inspect(cell))
  assert(cell[2].background == api.nvim_get_hl(0, { name = group }).bg, char .. " lost " .. group)
end
local function no_diff(target)
  local ns = api.nvim_get_namespaces()["review.diff"]
  assert(
    not ns or #api.nvim_buf_get_extmarks(target, ns, 0, -1, {}) == 0,
    "Unexpected diff in " .. api.nvim_buf_get_name(target)
  )
end
local function bubbles(target)
  local signs = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(target, -1, 0, -1, { type = "sign", details = true })) do
    if vim.trim(mark[4].sign_text or "") == "" then
      local line = mark[2] + 1
      assert(not signs[line], "Duplicate review signs on line " .. line)
      signs[line] = mark[4].sign_hl_group
    end
  end
  return signs
end
local function source()
  assert(api.nvim_get_current_buf() == buf and api.nvim_get_current_win() == win)
  assert(api.nvim_get_current_tabpage() == tab and #api.nvim_list_tabpages() == 1)
  assert(vim.bo.buftype == "" and vim.bo.filetype == "lua" and vim.fn.getcwd() == root)
  assert(vim.treesitter.highlighter.active[buf], "No Tree-sitter highlighter")
  assert(vim.treesitter.get_parser(buf):lang() == "lua")
end
local function tree_text()
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    local b = api.nvim_win_get_buf(w)
    if vim.bo[b].filetype == "NvimTree" then
      return table.concat(api.nvim_buf_get_lines(b, 0, -1, false), "\n"), w
    end
  end
  return ""
end
local function tree_highlight(name, group)
  local _, win = tree_text()
  if not win then
    return
  end
  local b = api.nvim_win_get_buf(win)
  for i, line in ipairs(api.nvim_buf_get_lines(b, 0, -1, false)) do
    local start = line:find(name, 1, true)
    if start then
      local marks = api.nvim_buf_get_extmarks(b, -1, { i - 1, 0 }, { i - 1, -1 }, { details = true })
      for _, mark in ipairs(marks) do
        local details = mark[4]
        if details.hl_group == group then
          return line:sub(mark[3] + 1, details.end_col)
        end
      end
    end
  end
end
local function tree_status(name)
  local _, win = tree_text()
  if not win then
    return
  end
  local b = api.nvim_win_get_buf(win)
  local ns = api.nvim_get_namespaces()["review.tree"]
  local colors = {
    [""] = "GitSignsAdd",
    [""] = "GitSignsDelete",
    [""] = "ReviewTreeChanged",
    [""] = "ReviewTreeRenamed",
  }
  for row, line in ipairs(api.nvim_buf_get_lines(b, 0, -1, false)) do
    if line:find(name, 1, true) then
      local marks = api.nvim_buf_get_extmarks(
        b,
        ns,
        { row - 1, 0 },
        { row - 1, -1 },
        { details = true, type = "virt_text" }
      )
      if #marks == 0 then
        return
      end
      local col, details = marks[1][3], marks[1][4]
      assert(#marks == 1 and #details.virt_text == 1, "Expected one status icon for " .. name)
      assert(
        details.virt_text_pos == "overlay" and col == line:find("%S") - 3,
        "Status shifted the file icon for " .. name
      )
      local icon, color = unpack(details.virt_text[1])
      assert(colors[icon] == color and vim.fn.strdisplaywidth(icon) == 1, vim.inspect(details))
      return icon, details.sign_text and vim.trim(details.sign_text), details.sign_hl_group
    end
  end
end
local function map(lhs)
  return vim.fn.maparg(lhs, "n", false, true)
end
wait_for(function()
  return #vim.lsp.get_clients({ bufnr = buf, name = "lua_ls" }) > 0 and map("gd").callback
end, "lua_ls and Telescope did not attach")
local client = vim.lsp.get_clients({ bufnr = buf, name = "lua_ls" })[1]
local previous = {}
for _, k in ipairs({
  "K",
  "gd",
  "gr",
  "gx",
  "o",
  " ga",
  " gd",
  " gu",
  "j",
  "k",
  "za",
  "zA",
  "zc",
  "zo",
  "zC",
  "zO",
  "zm",
  "zr",
  "zM",
  "zR",
}) do
  previous[k] = map(k)
end
source()
local original = text()
local disk = vim.fn.readfile(path)
api.nvim_buf_set_lines(buf, -1, -1, false, { "-- existing unsaved edit" })
local pending = text()
local tick = api.nvim_buf_get_changedtick(buf)
api.nvim_win_set_cursor(win, { 3, 37 })
local original_column = vim.wo.signcolumn
vim.cmd("ReviewDemo!")
source()
assert(tree_text() == "", "Review opened the closed tree")
local signs = bubbles(buf)
assert(signs[3] and signs[5] and signs[7], "Missing review signs")
assert(signs[3] ~= signs[5] and signs[3] ~= signs[7] and signs[5] ~= signs[7])
local diagnostics = api.nvim_create_namespace("review.test.diagnostics")
vim.diagnostic.set(diagnostics, buf, {
  { lnum = 2, col = 0, message = "Test error", severity = vim.diagnostic.severity.ERROR },
}, { signs = true, underline = false, virtual_text = false })
vim.cmd.redraw()
assert(vim.wo.signcolumn == "auto:1-2", "No room for simultaneous diagnostics and comments")
assert(#api.nvim_buf_get_extmarks(buf, -1, { 2, 0 }, { 2, -1 }, { type = "sign" }) >= 2)
local function border_aligned()
  local id = api.nvim_get_namespaces()["review.threads"]
  local marks = api.nvim_buf_get_extmarks(
    buf,
    id,
    { 2, 0 },
    { 2, -1 },
    { type = "virt_lines", details = true }
  )
  local gutter = marks[1][4].virt_lines[1][1][1]
  return vim.fn.strdisplaywidth(gutter) == vim.fn.getwininfo(win)[1].textoff
end
wait_for(border_aligned, "The border shifted when diagnostics widened the gutter")
key(" gr")
vim.cmd.redraw()
vim.cmd("ReviewDemo!")
vim.cmd.redraw()
wait_for(border_aligned, "The border shifted when review mode opened over existing diagnostics")
assert(
  overlay():find("mira") and overlay():find("session%-expired") and overlay():find("ReviewDivider"),
  overlay()
)
assert(text() == pending and vim.bo.modified)
local labels = {}
for _, lhs in ipairs({ " ga", " gf", " gi", " gt", " gx" }) do
  labels[lhs] = assert(map(lhs).desc)
end
key("j")
for lhs, desc in pairs(labels) do
  assert(map(lhs).desc == desc, "Missing which-key description in the reader for " .. lhs)
end
assert(vim.fn.getline("."):find("@mira 1 day ago", 1, true), "j skipped the first review comment")
assert(not vim.fn.getline("."):find("Can we warn"), "The comment body is still on the header row")
assert(not vim.bo.modifiable and not vim.bo.buflisted)
local function color(group)
  return api.nvim_get_hl(0, { name = group, link = false }).fg
end
local function header_color(text, group)
  api.nvim__inspect_cell(1, 0, 0)
  vim.cmd("redraw!")
  local col = assert(vim.fn.getline("."):find(text, 1, true))
  -- Sample inside the text, past the inline fold marker at the start of the row.
  local pos = vim.fn.screenpos(0, vim.fn.line("."), col + 1)
  local cell = api.nvim__inspect_cell(1, pos.row - 1, pos.col - 1)
  assert(cell[1] == text:sub(2, 2), vim.inspect(cell))
  assert(cell[2].foreground == color(group), text .. " lost " .. group)
end
local yellow = tonumber(require("user.colors.nord").yellow:sub(2), 16)
local white = color("Normal")
assert(white and white ~= yellow and color("ReviewPending") == yellow)
for _, group in ipairs({ "ReviewComment", "ReviewDraft", "ReviewBlock", "ReviewBold", "ReviewItalic" }) do
  assert(color(group) == white, group .. " should match the normal foreground")
end
local background = api.nvim_get_hl(0, { name = "ReviewBlock", link = false }).bg
assert(background and background ~= api.nvim_get_hl(0, { name = "Normal", link = false }).bg)
assert(background == api.nvim_get_hl(0, { name = "ReviewDraft", link = false }).bg)
assert(vim.wo.winhighlight:find("NormalFloat:ReviewBlock", 1, true))
assert(vim.wo.winhighlight:find("CursorLine:ReviewCursorLine", 1, true), "Reader uses the source cursor line")
assert(not vim.wo[win].winhighlight:find("ReviewCursorLine"), "Review cursor line leaked into code")
local active_bg = api.nvim_get_hl(0, { name = "ReviewCursorLine", link = false }).bg
for _, shift in ipairs({ 0, 8, 16 }) do
  local delta = bit.band(bit.rshift(active_bg, shift), 255) - bit.band(bit.rshift(background, shift), 255)
  assert(delta > 0 and delta <= 10, "Reader cursor line should be just lighter than the review background")
end
assert(not vim.fn.getline(1):find("│"), "The border became selectable comment text")
assert(color("Comment") ~= yellow and color("ReviewImage") ~= yellow)
assert(color("ReviewTime") == color("Comment") and color("ReviewTime") ~= color("ReviewAuthor"))
assert(color("ReviewAuthor") ~= color("ReviewComment") and color("ReviewAuthor") ~= color("ReviewPending"))
local chunks = {}
local ns = api.nvim_get_namespaces()["review.threads"]
local highlights = api.nvim_buf_get_extmarks(0, ns, { 0, 0 }, { 0, -1 }, { details = true })
for _, mark in ipairs(highlights) do
  local info = mark[4]
  chunks[info.hl_group] = vim.fn.getline(1):sub(mark[3] + 1, info.end_col)
end
assert(chunks.ReviewAuthor == "@mira" and chunks.ReviewTime:find("1 day ago", 1, true), vim.inspect(chunks))
for _, mark in ipairs(api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
  local info = mark[4]
  local text = vim.fn.getline(mark[2] + 1):sub(mark[3] + 1, info.end_col)
  if text:find("preserve any unsaved") then
    assert(color(info.hl_group) == white, "Unexpected reader color for " .. text)
  end
end
assert(vim.fn.getline(1):find("^%s*@mira "), "Review header includes a source comment marker")
assert(vim.trim(vim.fn.getline(2)) == "Can we warn users before the session expires?")
assert(vim.fn.getline(3):find("^%s*▧ "), "Image line includes a comment marker")
assert(vim.fn.getline(4):find("^%s*↳ @leo 3h ago ─"), "The divider should share the reply header")
assert(vim.fn.getline(5):find("Yes. We should preserve", 1, true))
assert(
  vim.fn.strdisplaywidth(vim.fn.getline(4):match("^(.-)@leo"))
    == vim.fn.strdisplaywidth(vim.fn.getline(5):match("^%s*")),
  "Reader text should start under the reply author"
)
key('^wve"zy')
assert(vim.fn.getreg("z") == "mira", "Cannot yank a word from the discussion")
key("2j")
assert(vim.fn.getline("."):find("session%-expired"))
key("G")
assert(vim.fn.getline("."):find("Yes. We should preserve", 1, true))
key("j")
source()
assert(vim.fn.line(".") == 4)
key("k")
assert(vim.fn.getline("."):find("preserve any unsaved"), "k skipped the last review comment")
assert(api.nvim_win_get_cursor(win)[1] == 3, "The current line number stayed below the discussion")
key(" gf")
source()
assert(vim.fn.line(".") == 3 and not overlay():find("session%-expired"))
assert(vim.deep_equal(bubbles(buf), signs), "Folding changed review signs")
key(" gf")
key("jk")
source()
assert(vim.fn.line(".") == 3)
key("1j")
key("k")
key("ggk")
source()
assert(vim.fn.line(".") == 3)
key("2j")
source()
assert(vim.fn.line(".") == 5)
key("j")
assert(vim.fn.getline("."):find("@sam 2 days ago") and vim.fn.getline("."):find("resolved"))
key("<Esc>")
source()
key("2k")
assert(vim.fn.line(".") == 3)
assert(text() == pending and api.nvim_buf_get_changedtick(buf) == tick)
for _, k in ipairs({ "K", "gd", "gr", "gx", "o" }) do
  assert(vim.deep_equal(map(k), previous[k]), k)
end
key(" gf")
assert(not overlay():find("session%-expired"))
key(" gf")
assert(overlay():find("session%-expired"))
local system, pane, send = vim.system, vim.env.WEZTERM_PANE, api.nvim_ui_send
local image, request
vim.env.WEZTERM_PANE = "407"
api.nvim_ui_send = function(data)
  image = data
end
vim.system = function(cmd, opts, cb)
  if vim.tbl_contains(cmd, "split-pane") then
    error("Image preview tried to split the terminal")
  end
  if cmd[1] == "bash" and cmd[4] and cmd[4]:match("preview%.bash$") then
    assert(vim.fn.filereadable(cmd[5]) == 1)
    request = cb
    return {
      is_closing = function()
        return false
      end,
      kill = function() end,
    }
  end
  return system(cmd, opts, cb)
end
key("j2j")
assert(vim.trim(vim.fn.getline(".")) == "▧ session-expired.png", vim.fn.getline("."))
assert(not overlay():find("K  preview") and overlay():find("ReviewImage"))
local function preview(keys, close)
  image, request = nil, nil
  key(keys)
  local float = api.nvim_get_current_win()
  local config = api.nvim_win_get_config(float)
  assert(config.relative == "editor" and request, "Expected a floating image preview")
  assert(config.width == vim.o.columns - 20 and config.height == vim.o.lines - 10)
  request({ code = 0, stdout = "test\0pixels" })
  wait_for(function()
    return image ~= nil
  end, "No image sent to WezTerm")
  assert(image:find("]1337;File=", 1, true) and image:find(vim.base64.encode("test\0pixels"), 1, true))
  key(close)
  assert(not api.nvim_win_is_valid(float))
  source()
  assert(vim.fn.line(".") == 3 and vim.deep_equal(map("K"), previous.K))
end
preview("K", "<Esc>")
preview(" gi", "q")
image = nil
key("j2jK")
key("q")
request({ code = 0, stdout = "late" })
vim.wait(50)
assert(not image, "Closed preview painted over the source")
vim.system, vim.env.WEZTERM_PANE, api.nvim_ui_send = system, pane, send
source()
print("PASS: K inside comments, Space g i, floating preview and close during load")
key(" ga")
assert(vim.bo.buftype == "acwrite" and vim.fn.getline(".") == "")
key("AMy review<CR>One more line<Esc>")
assert(vim.fn.getline(2) == "One more line", vim.fn.getline(2))
local edit = api.nvim_get_current_win()
api.nvim_set_current_win(win)
key(" ga")
assert(api.nvim_get_current_win() == edit and vim.bo.modified)
vim.cmd.write()
wait_for(function()
  return api.nvim_get_current_buf() == buf
end, "Did not return to source")
source()
assert(overlay():find("My review") and overlay():find("One more line"))
assert(overlay():find("just now"), "Missing creation time on a new draft")
assert(bubbles(buf)[3] == signs[7], "A pending reply should take precedence over an open thread")
assert(api.nvim_buf_get_changedtick(buf) == tick and text() == pending)
do
  local loc, qf = vim.fn.getloclist(win, { id = 0 }), vim.fn.getqflist({ id = 0 })
  local items = discussions("Can we warn")
  assert(#items >= 4 and vim.fn.getline("."):find("@mira 1 day ago", 1, true), vim.fn.getline("."))
  assert(vim.fn.getline("."):find("↳ 1", 1, true), vim.fn.getline("."))
  leave_panel("p")
  assert(vim.fn.search("@leo", "cw") > 0 and vim.fn.search("My review", "cw") == 0)
  key("q")
  assert(vim.bo.filetype == "trouble" and vim.fn.search("My review", "cw") > 0)
  leave_panel("p")
  assert(vim.fn.search("One more line", "cw") > 0 and vim.fn.search("@leo", "cw") == 0)
  key("q")
  local panel = api.nvim_get_current_win()
  for _, enter in ipairs({ "3G0j", "4G0k", "3G0 gp" }) do
    leave_panel("<C-k>")
    source()
    key(enter)
    local reader = api.nvim_get_current_win()
    assert(api.nvim_win_get_config(reader).relative ~= "", "Expected a comment window")
    key("<C-j>")
    assert(api.nvim_get_current_win() == panel, "Ctrl-j did not reach Trouble from " .. enter)
    assert(not api.nvim_win_is_valid(reader) and api.nvim_win_get_buf(win) == buf)
  end
  leave_panel("<C-k>")
  key("3G0 ga")
  key("AUnsent draft<Esc>")
  local draft = api.nvim_get_current_win()
  key("<C-j>")
  assert(api.nvim_get_current_win() == panel and api.nvim_win_get_config(draft).hide)
  leave_panel("<C-k>")
  wait_for(function()
    return api.nvim_get_current_win() == draft and not api.nvim_win_get_config(draft).hide
  end, "Draft did not return after Ctrl-k")
  assert(vim.bo.modified and vim.fn.getline(1) == "Unsent draft")
  key("q")
  source()
  key("<C-j>")
  assert(api.nvim_get_current_win() == panel)
  leave_panel("q")
  local function check_split(split, move, back)
    key("3G0j")
    local reader = api.nvim_get_current_win()
    key(move)
    assert(api.nvim_get_current_win() == reader, move .. " closed the comment without a neighbor")
    key("q")

    local neighbor = api.nvim_open_win(buf, false, { split = split, win = win })
    for _, enter in ipairs({ "3G0j", "3G0 gp" }) do
      key(enter)
      local float = api.nvim_get_current_win()
      assert(api.nvim_win_get_config(float).relative ~= "")
      key(move)
      assert(api.nvim_get_current_win() == neighbor, move .. " missed the " .. split .. " split")
      assert(not api.nvim_win_is_valid(float))
      key(back)
      source()
    end

    key("3G0 ga")
    key("AUnsent draft<Esc>")
    local edit = api.nvim_get_current_win()
    key(move)
    assert(api.nvim_get_current_win() == neighbor and api.nvim_win_get_config(edit).hide)
    -- Let the first resume check run before we navigate back.
    vim.schedule(function()
      key(back)
    end)
    wait_for(function()
      return api.nvim_get_current_win() == edit and not api.nvim_win_get_config(edit).hide
    end, "Draft did not return from the " .. split .. " split of the same file")
    assert(vim.bo.modified and vim.fn.getline(1) == "Unsent draft")
    key("q")
    api.nvim_win_close(neighbor, false)
    source()
  end
  check_split("left", "<C-h>", "<C-l>")
  check_split("above", "<C-k>", "<C-j>")
  check_split("right", "<C-l>", "<C-h>")
  check_split("below", "<C-j>", "<C-k>")
  print("PASS: Ctrl-h/j/k/l follow source splits from comments, previews and unsaved drafts")
  assert(vim.deep_equal(loc, vim.fn.getloclist(win, { id = 0 })))
  assert(vim.deep_equal(qf, vim.fn.getqflist({ id = 0 })))
end
source()
assert(vim.lsp.buf_is_attached(buf, client.id))
api.nvim_win_set_cursor(win, { 3, 36 })
local function definition(server, target)
  local result = server:request_sync(
    "textDocument/definition",
    vim.lsp.util.make_position_params(0, server.offset_encoding),
    1500,
    api.nvim_get_current_buf()
  )
  if result and result.result and result.result ~= vim.NIL and result.result[1] then
    local first = result.result[1]
    return (first.uri or first.targetUri or ""):find(target, 1, true)
  end
end
wait_for(function()
  return definition(client, "nord.lua")
end, "lua_ls did not resolve user.colors.nord")
key("gd")
wait_for(function()
  return api.nvim_buf_get_name(0):match("colors/nord.lua$")
end, "gd did not open nord.lua")
assert(vim.bo.filetype == "lua" and vim.treesitter.highlighter.active[api.nvim_get_current_buf()])
key("<C-o>")
wait_for(function()
  return api.nvim_get_current_buf() == buf
end, "Ctrl-o did not return to theme.lua")
assert(overlay():find("My review"))
key(" gr")
source()
assert(not overlay():find("My review") and vim.deep_equal(map(" ga"), previous[" ga"]))
assert(not next(bubbles(buf)), "Review signs still visible after toggle")
assert(vim.wo.signcolumn == original_column, "Sign column was not restored after gd and Ctrl-o")
assert(#vim.diagnostic.get(buf, { namespace = diagnostics }) == 1)
vim.diagnostic.reset(diagnostics, buf)
assert(vim.deep_equal(map("j"), previous.j) and vim.deep_equal(map("k"), previous.k))
for lhs, old in pairs(previous) do
  assert(vim.deep_equal(map(lhs), old), "Review mode leaked the " .. lhs .. " mapping")
end
assert(not next(map("<Plug>(ReviewDown)")) and not next(map("<Plug>(ReviewUp)")))
assert(tree_text() == "")
assert(vim.lsp.buf_is_attached(buf, client.id))
assert(vim.bo.modified and text() == pending and vim.deep_equal(disk, vim.fn.readfile(path)))
print("PASS: file buffers, Lua Tree-sitter, lua_ls, Telescope gd, Ctrl-o, NvimTree, drafts, Trouble preview")
local clock, elapsed = os.time, 2 * 3600
os.time = function(t)
  return t and clock(t) or clock() + elapsed
end
vim.cmd("ReviewDemo!")
assert(overlay():find("My review") and overlay():find("2h ago"), "Draft age did not survive reopening")
key(" ga")
assert(vim.fn.getline(1) == "", "Space g a on code reopened a draft instead of starting a thread")
vim.cmd("q!")
choose("jG", "edit")
assert(vim.fn.getline(1) == "My review")
key("A updated<Esc>")
vim.cmd.write()
wait_for(function()
  return api.nvim_get_current_buf() == buf
end, "Closing edited review")
assert(overlay():find("updated") and not overlay():find("updated.*updated"))
assert(overlay():find("2h ago"), "Editing reset the creation time")
elapsed = elapsed + 3600
api.nvim_exec_autocmds("CursorHold", { buffer = buf, group = "ReviewProject" })
assert(overlay():find("3h ago") and not overlay():find("2h ago"), "Draft age did not refresh")
os.time = clock
print("PASS: review author and age, draft creation time, refresh and which-key labels")
key(" gr")
assert(original ~= pending and text() == pending)

-- Exercise real Git history without depending on which dotfiles are dirty.
local fixture = vim.fn.tempname()
assert(vim.fn.mkdir(fixture, "p") == 1)
local function git(...)
  local cmd = {
    "git",
    "-c",
    "core.hooksPath=/dev/null",
    "-c",
    "commit.gpgSign=false",
    "-c",
    "user.name=Review",
    "-c",
    "user.email=review@example.invalid",
    ...,
  }
  local result = system(cmd, { cwd = fixture, env = { GIT_CONFIG_GLOBAL = "/dev/null" } }):wait()
  assert(result.code == 0, result.stderr)
  return vim.trim(result.stdout)
end
git("init", "-b", "main")
vim.fn.mkdir(fixture .. "/legacy")
vim.fn.writefile({ "-- original timeout", "return 900" }, fixture .. "/legacy/old timer.lua")
vim.fn.mkdir(fixture .. "/lib")
vim.fn.writefile({ "return 15" }, fixture .. "/lib/before.lua")
for _, name in ipairs({ "session", "clean" }) do
  vim.fn.writefile({ "return 1" }, fixture .. "/" .. name .. ".lua")
end
vim.fn.writefile({ "-- obsolete", "return 1", "-- old footer" }, fixture .. "/other.lua")
local function signature(kind)
  vim.fn.writefile(
    { "package demo", "func checkout(", "\treturnURL " .. kind .. ",", ") {}" },
    fixture .. "/signature.go"
  )
end
signature("string")
local scroll_lines = vim.tbl_map(function(n)
  return "-- line " .. n
end, vim.fn.range(1, 240))
local long_deleted = "-- " .. ("abcdefghij"):rep(17) .. "界é end"
scroll_lines[137], scroll_lines[201] = long_deleted, long_deleted
vim.fn.writefile(scroll_lines, fixture .. "/scroll.lua")
vim.fn.writefile({ "-- keep this header across a rename", "return 4" }, fixture .. "/old name.lua")
git("add", ".")
git("commit", "-m", "base")
git("checkout", "-b", "session-timeout")
git("rm", "legacy/old timer.lua", "lib/before.lua")
vim.fn.mkdir(fixture .. "/lib")
vim.fn.writefile({ "return true" }, fixture .. "/lib/added.lua")
git("add", "lib/added.lua")
git("mv", "old name.lua", "moved.lua")
vim.fn.writefile({ "-- keep this header across a rename", "return 5" }, fixture .. "/moved.lua")
vim.fn.writefile(
  { "local ttl = 900", "", "local token = 1", "", "return token + ttl" },
  fixture .. "/session.lua"
)
git("commit", "-am", "change session")
git("switch", "main")
vim.fn.writefile({ "return 42" }, fixture .. "/session.lua")
git("commit", "-am", "base advanced after branching")
local base = git("rev-parse", "HEAD")
git("switch", "session-timeout")
git("remote", "add", "origin", "https://github.com/example/example.git")
vim.fn.writefile({ "return 2" }, fixture .. "/other.lua")
signature("url.URL")
vim.fn.writefile(
  vim.list_extend(vim.list_slice(scroll_lines, 1, 60), vim.list_slice(scroll_lines, 181, 200)),
  fixture .. "/scroll.lua"
)
vim.fn.writefile(vim.list_slice(scroll_lines, 202), fixture .. "/scroll.lua", "a")
vim.fn.writefile({ "return 3" }, fixture .. "/new.lua")
local head = git("rev-parse", "HEAD")
local scenario, deferred = "pr", nil
local remote
local argv = {}
local warnings, notify = {}, vim.notify
vim.notify = function(msg, level, ...)
  if level == vim.log.levels.WARN then
    table.insert(warnings, msg)
  else
    notify(msg, level, ...)
  end
end
vim.system = function(args, opts, cb)
  if args[1] ~= "gh" or opts.cwd ~= fixture then
    return system(args, opts, cb)
  end
  local job = { kill = function() end }
  if remote then
    cb(remote:request(args, opts))
    return job
  end
  if opts.stdin then
    assert(vim.json.decode(opts.stdin).query:match("^query ReviewState"), "Unexpected offline mutation")
    cb({ code = 1, stderr = "offline" })
    return job
  end
  table.insert(argv, args)
  if scenario == "delay" then
    deferred = cb
    return job
  end
  if scenario == "none" or scenario == "failure" then
    cb({ code = 1, stderr = scenario == "none" and "no pull requests found for branch main" or "HTTP 401" })
    return job
  end
  local result
  if args[2] == "pr" then
    assert(args[3] == "view")
    if table.concat(args, " "):find("changedFiles") then
      assert(table.concat(args, " "):find("baseRefOid"), "Missing PR base for the diff")
    end
    result = {
      id = "PR_demo",
      number = 77,
      state = "OPEN",
      title = "Review fixture",
      headRefOid = head,
      baseRefOid = scenario == "missing" and ("0"):rep(40) or base,
      changedFiles = 5,
    }
  elseif table.concat(args, " "):find("viewerViewedState") then
    local q = table.concat(args, " ")
    assert(q:find("files%(") and q:find("after: %$endCursor") and q:find("changeType"))
    assert(vim.tbl_contains(args, "--paginate") and vim.tbl_contains(args, "--slurp"))
    local function page(files, more)
      return {
        data = {
          viewer = { id = "viewer" },
          node = {
            id = "PR_demo",
            headRefOid = head,
            baseRefOid = scenario == "missing" and ("0"):rep(40) or base,
            files = { nodes = files, pageInfo = { hasNextPage = more } },
          },
        },
      }
    end
    result = {
      page({
        { path = "session.lua", changeType = "MODIFIED", viewerViewedState = "DISMISSED" },
        { path = "moved.lua", changeType = "RENAMED", viewerViewedState = "UNVIEWED" },
      }, true),
      page({
        { path = "legacy/old timer.lua", changeType = "DELETED", viewerViewedState = "VIEWED" },
        { path = "lib/added.lua", changeType = "ADDED", viewerViewedState = "VIEWED" },
        { path = "lib/before.lua", changeType = "DELETED", viewerViewedState = "UNVIEWED" },
      }, false),
    }
  else
    assert(args[2] == "api" and args[3] == "graphql" and vim.tbl_contains(args, "id=PR_demo"))
    assert(vim.tbl_contains(args, "--paginate") and vim.tbl_contains(args, "--slurp"))
    assert(table.concat(args, " "):find("createdAt"), "Missing creation time in the GraphQL query")
    assert(table.concat(args, " "):find("viewerDidAuthor"), "Missing ownership in the GraphQL query")
    assert(table.concat(args, " "):find("startLine"), "Missing first line of PR ranges")
    local function page(line, body, state, created, path)
      local thread = {
        id = "thread-" .. line,
        path = path or "session.lua",
        isOutdated = path ~= nil,
        originalLine = line,
        line = path and vim.NIL or line,
        startLine = line == 5 and 4 or vim.NIL,
        diffSide = "RIGHT",
        comments = {
          totalCount = 1,
          nodes = {
            {
              id = "comment-" .. line,
              viewerDidAuthor = line == 5,
              pullRequestReview = { id = "existing" },
              author = { login = line == 5 and "my_login" or "reviewer" },
              body = body,
              state = state,
              createdAt = created,
            },
          },
        },
      }
      return {
        data = {
          viewer = { id = "viewer" },
          node = {
            id = "PR_demo",
            headRefOid = head,
            baseRefOid = scenario == "missing" and ("0"):rep(40) or base,
            reviewThreads = { nodes = { thread } },
          },
        },
      }
    end
    result = {
      page(3, "Thread from the PR", "SUBMITTED", os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() - 3 * 3600)),
      page(5, "Pending review", "PENDING", os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() - 20 * 60)),
      page(1, "Removed anchor", "SUBMITTED"),
      page(2, "Old timer discussion", "SUBMITTED", nil, "legacy/old timer.lua"),
      page(9, "Before the rename", "SUBMITTED", nil, "moved.lua"),
    }
    if scenario == "refreshed" then
      result = { page(3, "Updated discussion", "SUBMITTED") }
    end
  end
  cb({ code = 0, stdout = vim.json.encode(result) })
  return job
end
local tree = require("nvim-tree.api").tree
vim.cmd.cd(fixture)
vim.cmd.edit("session.lua")
local session = api.nvim_get_current_buf()
api.nvim_buf_set_lines(session, 0, 0, false, { "-- unsaved line" })
api.nvim_buf_set_lines(session, 1, 2, false, { "local ttl = 1200" })
local function review_marks()
  return api.nvim_buf_get_extmarks(
    session,
    api.nvim_get_namespaces()["review.threads"],
    0,
    -1,
    { details = true, type = "virt_lines" }
  )
end
do
  local down, fold = map("j"), map("za")
  wait_for(function()
    return bubbles(session)[4] == signs[3]
  end, "Opening a file did not load PR signs")
  assert(vim.deep_equal(bubbles(session), { [4] = signs[3], [5] = signs[7] }))
  assert(not table.concat(argv[1], " "):find("files"), "Automatic signs requested the PR file list")
  assert(#review_marks() == 0 and not tree.is_visible() and not next(map(" ga")))
  assert(not require("review").filter(fixture .. "/clean.lua"))
  no_diff(session)
  wait_for(function()
    return map("K").callback == require("user.hover").open
  end, "K no longer runs LSP hover")
  assert(vim.deep_equal(map("j"), down) and vim.deep_equal(map("za"), fold))
  assert(map(" gp").desc, "Missing preview mapping")
  api.nvim_win_set_cursor(win, { 5, 0 })
  key(" gp")
  assert(api.nvim_win_get_config(0).relative ~= "" and not vim.bo.modifiable)
  local preview = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(preview:find("Pending review") and preview:find("L5–L6"), preview)
  key("q")
  assert(api.nvim_get_current_win() == win and vim.fn.line(".") == 5)
  api.nvim_buf_set_lines(session, 0, 0, false, { "-- extra line" })
  assert(bubbles(session)[6] == signs[7], "A passive sign did not follow an edit")
  api.nvim_win_set_cursor(win, { 6, 0 })
  key(" gp")
  assert(vim.fn.getline(1):find("L6–L7"), "Preview did not follow the range")
  key("<Esc>")
  api.nvim_buf_set_lines(session, 0, 1, false, {})
  vim.cmd.edit("other.lua")
  assert(not next(bubbles(0)) and vim.wo.signcolumn == original_column)
  local items = discussions("Thread from the PR")
  assert(#items == 5 and not require("review").current())
  leave_panel("K")
  assert(vim.fn.search("Thread from the PR", "cw") > 0)
  key("q")
  leave_panel("<CR>")
  assert(api.nvim_get_current_buf() == session and vim.fn.line(".") == 4)
  key(" gt")
  assert(not require("trouble").is_open("review") and #review_marks() == 0)
  assert(not next(map(" ga")) and not tree.is_visible())
  no_diff(session)
  assert(#argv == 2, "Opening another file repeated the background PR lookup")
  scenario = "refreshed"
  key(" gu")
  wait_for(function()
    return bubbles(session)[4] and not bubbles(session)[5]
  end, "Passive refresh left a stale sign")
  assert(#argv == 4 and not require("review").current() and #review_marks() == 0)
  assert(#discussions("Updated discussion") == 1)
  local panel = api.nvim_get_current_win()
  scenario = "failure"
  key(" gu")
  wait_for(function()
    return warnings[#warnings] and warnings[#warnings]:find("HTTP 401")
  end, "Missing refresh warning")
  table.remove(warnings)
  assert(bubbles(session)[4] and vim.fn.search("Updated discussion", "cnw") > 0)
  scenario = "pr"
  key(" gu")
  wait_for(function()
    return bubbles(session)[5] and vim.fn.search("Pending review", "cnw") > 0
  end, "Passive refresh did not update Trouble")
  assert(api.nvim_get_current_win() == panel and not require("review").current())
  key(" gt")
  assert(api.nvim_get_current_buf() == session)
  api.nvim_win_set_cursor(win, { 4, 0 })
  scenario = "none"
  key(" gp gu")
  wait_for(function()
    return api.nvim_get_current_win() == win and not next(bubbles(session))
  end, "Refresh from a preview left stale comments after the PR closed")
  print("PASS: passive refresh from source and Trouble, failed lookup keeps threads and signs")
  -- Reproduce a branch switch while gh is still looking up the preceding branch.
  local info = vim.b[session].gitsigns_status_dict
  local function switch(branch)
    vim.b[session].gitsigns_status_dict = vim.tbl_extend("force", info, { head = branch })
    api.nvim_exec_autocmds("User", {
      pattern = "GitSignsUpdate",
      group = "ReviewBackground",
      data = { buffer = session },
    })
  end
  scenario = "delay"
  switch("previous")
  assert(deferred and not next(bubbles(session)), "Old branch signs survived a switch")
  scenario = "pr"
  switch(info.head)
  key(" gt")
  wait_for(function()
    return vim.bo.filetype == "trouble" and vim.fn.search("Pending review", "cw") > 0
  end, "Space g t did not wait for the background lookup")
  key(" gt")
  wait_for(function()
    return api.nvim_get_current_buf() == session
  end, "Space g t did not close the passive panel")
  wait_for(function()
    return bubbles(session)[4] == signs[3]
  end, "No signs after returning to the PR")
  local requests = #argv
  deferred({ code = 0, stdout = vim.json.encode({ state = "OPEN", id = "stale" }) })
  vim.wait(50)
  assert(#argv == requests and bubbles(session)[5] == signs[7], "Late GitHub response reused")
  argv = {}
end
tree.open({ path = fixture })
do
  local outside = vim.fn.tempname()
  vim.fn.mkdir(outside, "p")
  vim.cmd("noautocmd lcd " .. vim.fn.fnameescape(outside))
  assert(tree.get_nodes().absolute_path == fixture)
  assert(require("review.project").root() == fixture, "Review followed the tree window's unrelated cwd")
  vim.cmd("noautocmd lcd " .. vim.fn.fnameescape(fixture))
end
api.nvim_set_current_win(win)
local prior_tree = tree.winid()
key(" gr")
wait_for(function()
  return vim.inspect(review_marks()):find("Thread from the PR")
end, "Missing GitHub review")
do
  local items = discussions("Removed anchor")
  assert(#items == 5 and vim.fn.getline("."):find("unavailable"))
  local panel = api.nvim_get_current_win()
  leave_panel("K")
  assert(vim.bo.filetype ~= "trouble" and vim.fn.search("Removed anchor", "cw") > 0)
  assert(not vim.wo.winhighlight:find("NormalFloat:"), "Trouble preview overrides the popup background")
  key("q")
  assert(api.nvim_get_current_win() == panel)
  leave_panel("<CR>")
  assert(
    api.nvim_get_current_win() == win and api.nvim_get_current_buf() == session and vim.fn.line(".") == 1
  )
  api.nvim_set_current_win(panel)
  assert(vim.fn.search("Before the rename", "cw") > 0 and vim.fn.getline("."):find("outdated"))
  leave_panel("<CR>")
  assert(
    api.nvim_buf_get_name(0) == fixture .. "/moved.lua" and vim.fn.line(".") == 2,
    "Outdated comment did not open its file"
  )
  api.nvim_set_current_win(panel)
  assert(vim.fn.search("Old timer discussion", "cw") > 0 and vim.fn.getline("."):find("deleted"))
  local removed = fixture .. "/legacy/old timer.lua"
  assert(vim.fn.bufnr(removed) == -1)
  leave_panel("K")
  assert(vim.fn.search("Old timer discussion", "cw") > 0 and vim.fn.bufnr(removed) == -1)
  vim.wait(200)
  key("q")
  assert(vim.fn.getline("."):find("Old timer discussion"), "Preview moved the Trouble selection")
  leave_panel("<CR>")
  assert(api.nvim_get_current_win() == win and vim.bo.readonly and not vim.bo.modifiable)
  assert(vim.fn.line(".") == 2 and vim.fn.getline(".") == "return 900" and vim.fn.bufnr(removed) == -1)
  key("q")
  assert(
    api.nvim_get_current_win() == panel
      and api.nvim_buf_get_name(api.nvim_win_get_buf(win)) == fixture .. "/moved.lua"
  )
  assert(vim.fn.search("session\\.lua", "cw") > 0)
  leave_panel("<CR>")
  assert(api.nvim_get_current_buf() == session, "Enter on a file heading should open its source")
  api.nvim_set_current_win(panel)
  assert(vim.fn.search("Pending review", "cw") > 0 and vim.fn.getline("."):find("L5–L6"))
  leave_panel("o")
  assert(api.nvim_get_current_buf() == session and vim.fn.line(".") == 5)
end
do
  local changes = diff(session)
  assert(
    vim.deep_equal(changes.removed, { { 0, "return 1" } }),
    "Expected the merge base, not the current main branch"
  )
  assert(vim.tbl_count(changes.added) == 6 and changes.added[1] and changes.added[6], "Missing unsaved edits")
  assert(vim.fn.getline(1) == "-- unsaved line" and vim.fn.getline(2) == "local ttl = 1200")
  vim.cmd.edit("moved.lua")
  local moved = diff(0)
  assert(tonumber(moved.numbers[1]) == 2)
  assert(moved.syntax["@number.lua"] == "4", "Missing Tree-sitter on deleted Lua number")
  assert(vim.deep_equal(moved.added, { [2] = true }) and vim.deep_equal(moved.removed, { { 1, "return 4" } }))
  assert(
    vim.deep_equal(moved.old_text, { "4" }) and vim.deep_equal(moved.new_text, { { 2, "5" } }),
    "Expected only the changed digits to stand out"
  )
  api.nvim_set_current_buf(session)
end
assert(
  #argv == 3
    and vim.inspect(review_marks()):find("Pending review")
    and vim.inspect(review_marks()):find("ReviewPending")
    and vim.inspect(review_marks()):find("20m ago")
)
assert(
  #review_marks() == 2 and review_marks()[1][2] == 3 and review_marks()[2][2] == 5,
  "Threads did not follow existing unsaved edits"
)
assert(vim.inspect(review_marks()):find("L5–L6"), "PR range did not follow unsaved edits")
assert(vim.deep_equal(bubbles(session), { [4] = signs[3], [5] = signs[7] }))
api.nvim_win_set_cursor(win, { 4, 0 })
key("j")
assert(vim.trim(vim.fn.getline(".")) == "@reviewer 3h ago")
key(" gd")
assert(vim.trim(vim.fn.getline(".")) == "@reviewer 3h ago", "Delete acted on another author's comment")
key("j")
assert(vim.trim(vim.fn.getline(".")) == "Thread from the PR")
key("j")
assert(api.nvim_get_current_buf() == session and vim.fn.line(".") == 5)
do
  local function save()
    local prior = #warnings
    vim.cmd.write()
    wait_for(function()
      return api.nvim_get_current_buf() == session and #warnings > prior
    end, "Closing a PR draft")
    assert(warnings[#warnings]:find("offline") and overlay(session):find("◇ local"))
  end
  discussions("Thread from the PR")
  local panel = api.nvim_get_current_buf()
  leave_panel("<CR>")
  assert(api.nvim_get_current_buf() == session and vim.fn.line(".") == 4)
  key("j ga")
  assert(vim.fn.getline(1) == "", "Another author should get a reply immediately")
  key("AI agree<Esc>")
  save()
  wait_for(function()
    local rows = table.concat(api.nvim_buf_get_lines(panel, 0, -1, false), "\n")
    return rows:find("local @reviewer") and rows:find("↳ 1 Thread from the PR")
  end, "Trouble did not refresh the pending reply")
  api.nvim_win_set_cursor(win, { 6, 0 })
  choose("j", "edit")
  assert(vim.fn.getline(1) == "Pending review")
  key("A revised<Esc>")
  save()
  choose("j", "reply")
  key("AFollow up<Esc>")
  save()
  key(" gr")
  assert(not require("trouble").is_open("review"), "Review left its Trouble panel open")
  key(" gr")
  wait_for(function()
    return overlay(session):find("Follow up")
  end, "The PR lost its replies")
  assert(overlay(session):find("Pending review revised") and overlay(session):find("I agree"))
  assert(#review_marks() == 2, "Replies created independent discussions")
  key("jzc")
  assert(vim.fn.getline("."):find("1 reply") and not overlay(session):find("Follow up"))
  assert(overlay(session):find("I agree"), "Folding the second discussion affected the first")
  key("zoq")
  delete_pending("j")
  assert(overlay(session):find("Pending review") and not overlay(session):find("revised"))
  assert(overlay(session):find("Follow up"), "Clearing a local GitHub edit removed its replies")
  delete_pending("j", true)
  assert(overlay(session):find("Pending review"), "Deleted a GitHub original")
  key("q")
  assert(#argv == 6, "A local action tried to post to GitHub")
  assert(#warnings == 3, vim.inspect(warnings))
  warnings = {}
end
vim.cmd.split()
local split = api.nvim_get_current_win()
assert(vim.wo[split].signcolumn == "auto:1-2")
api.nvim_set_current_win(win)
assert(
  tree.winid() == prior_tree
    and tree_status("session.lua") == ""
    and tree_status("moved.lua") == ""
    and tree_status("old timer.lua") == ""
    and tree_status("added.lua") == ""
    and not tree_status("other.lua")
    and not tree_status("clean.lua")
    and tree_text():find("other.lua", 1, true)
    and tree_text():find("clean.lua", 1, true),
  tree_text()
)
api.nvim_set_current_win(prior_tree)
do
  local _, viewed, green = tree_status("old timer.lua")
  local _, changed, yellow = tree_status("session.lua")
  assert(viewed == "✓" and green == "ReviewTreeAdded" and select(2, tree_status("added.lua")) == "✓")
  assert(changed == "↻" and yellow == "ReviewTreeChanged" and not select(2, tree_status("moved.lua")))
  assert(tree_highlight("moved.lua", "ReviewFile") == "moved.lua")
  local rows = tree_text()
  assert(not rows:find("  Deleted", 1, true) and not rows:find("legacy/old timer.lua", 1, true), rows)
  assert(rows:find("legacy", 1, true) < rows:find("old timer.lua", 1, true), rows)
  assert(rows:find("old timer.lua", 1, true) < rows:find("added.lua", 1, true), rows)
  assert(rows:find("added.lua", 1, true) < rows:find("before.lua", 1, true), rows)
  assert(rows:find("before.lua", 1, true) < rows:find("clean.lua", 1, true), rows)
  assert(tree_highlight("old timer.lua", "ReviewTreeDeleted") == "old timer.lua")
  assert(vim.fn.search("legacy", "cw") > 0)
  assert(tree.get_node_under_cursor().absolute_path == fixture .. "/legacy")
  key("<CR>")
  assert(not tree_text():find("old timer.lua", 1, true), "Collapsing a deleted folder left its child visible")
  key("<CR>")
  assert(tree_status("old timer.lua") == "")
  assert(vim.fn.search("added.lua", "cw") > 0)
  assert(tree.get_node_under_cursor().absolute_path == fixture .. "/lib/added.lua")
  assert(not require("review").tree.open_deleted())
  assert(vim.fn.search("before.lua", "cw") > 0)
  key("<C-v>")
  assert(vim.bo.readonly and vim.fn.getline(1) == "return 15" and api.nvim_get_current_win() ~= win)
  key("q")
  assert(api.nvim_get_current_win() == prior_tree and api.nvim_win_get_buf(win) == session)
  local restored = fixture .. "/lib/before.lua"
  vim.fn.writefile({ "return 20" }, restored)
  tree.reload()
  assert(vim.fn.count(tree_text(), "before.lua") == 1 and not tree_status("before.lua"))
  assert(not tree_highlight("before.lua", "ReviewTreeDeleted"))
  assert(vim.fn.search("before.lua", "cw") > 0)
  assert(tree.get_node_under_cursor().fs_stat and not require("review").tree.open_deleted())
  assert(vim.fn.rename(restored, vim.fn.tempname()) == 0)
  tree.reload()
  assert(tree_status("before.lua") == "")
  assert(vim.fn.search("old timer.lua", "cw") > 0)
  assert(tree.get_node_under_cursor().absolute_path == fixture .. "/legacy/old timer.lua")
  key("<CR>")
  assert(api.nvim_get_current_win() == win, "The deleted file did not open in the source window")
  assert(vim.bo.buftype == "nofile" and vim.bo.readonly and not vim.bo.modifiable)
  assert(vim.bo.filetype == "lua" and vim.fn.getline(1) == "-- original timeout")
  assert(vim.fn.getline(2) == "return 900" and vim.fn.filereadable(fixture .. "/legacy/old timer.lua") == 0)
  assert(not pcall(vim.cmd.write), "A deleted file was writable")
  key("q")
  assert(api.nvim_get_current_win() == prior_tree and api.nvim_win_get_buf(win) == session)
  assert(vim.bo[session].modified, "Opening a deleted file lost unsaved edits")
  tree.reload()
  assert(vim.fn.count(tree_text(), "old timer.lua") == 1, "Duplicate deletion on refresh")
  assert(vim.fn.isdirectory(fixture .. "/legacy") == 0, "Review created a deleted folder on disk")
end
key("U")
wait_for(function()
  return not tree_text():find("clean.lua", 1, true) and not tree_text():find("other.lua", 1, true)
end, "U did not hide files outside the PR")
assert(tree_status("old timer.lua") == "")
key("U")
assert(tree_text():find("clean.lua", 1, true), "U did not restore the full tree")
assert(vim.fn.search("old timer.lua", "cw") > 0)
key("o")
assert(vim.bo.readonly)
key(" gr")
assert(api.nvim_get_current_buf() == session and vim.bo.modified, "Review left a deleted preview open")
assert(tree.winid() == prior_tree and #review_marks() == 0)
assert(not tree_text():find("legacy", 1, true) and not tree_text():find("old timer.lua", 1, true))
assert(not tree_status("session.lua"))
no_diff(session)
assert(vim.wo[win].signcolumn == "auto:1-2" and vim.wo[split].signcolumn == "auto:1-2")
assert(vim.deep_equal(bubbles(session), { [4] = signs[7], [5] = signs[7] }), "Lost pending replies")
assert(#argv == 6, "Turning review off fetched the thread list again")
api.nvim_win_close(split, false)
tree.close()
do
  local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/github.lua"
  remote = dofile(script)(base, head)
  remote:test(session, key, choose, delete_pending, wait_for, overlay, warnings, tree_status)
  remote = nil
  assert(#warnings == 8, vim.inspect(warnings))
  warnings = {}
end
scenario = "none"
key(" gr")
wait_for(function()
  return map(" ga").desc
end, "Branch review did not start")
assert(vim.fn.maparg(" gv", "n") == "", "Branch review exposed a GitHub action")
assert(not tree.is_visible() and not require("review").filter(fixture .. "/clean.lua"))
do
  local s = require("review").current()
  scenario = "delay"
  key(" gu")
  local request = deferred
  assert(s.refreshing and request)
  key(" gu")
  assert(deferred == request and #warnings == 1 and warnings[1]:find("before refreshing"))
  warnings = {}
  key(" gr")
  request({ code = 1, stderr = "no pull requests found" })
  vim.wait(50)
  assert(not require("review").current() and s.stopped and vim.deep_equal(map(" gu"), previous[" gu"]))
  scenario = "none"
  key(" gr")
  wait_for(function()
    return map(" gu").desc
  end, "Branch review did not restart after refresh cancellation")
end
key(" e")
assert(tree_text():find("clean.lua", 1, true), "The tree reopened with a stale review filter")
wait_for(function()
  return tree_status("session.lua") == ""
    and tree_status("other.lua") == ""
    and tree_status("moved.lua") == ""
    and tree_status("new.lua") == ""
    and tree_status("old timer.lua") == ""
    and vim.wo[tree.winid()].winbar:find("U filter")
end, "No branch fallback")
assert(tree_text():find("clean.lua", 1, true))
assert(not tree_text():find("old name.lua", 1, true), "A rename appeared as a deletion")
do
  local s = require("review").current()
  local panel = tree.winid()
  key("U")
  assert(s.filtered and not tree_text():find("clean.lua", 1, true))
  vim.fn.writefile({}, fixture .. "/empty.lua")
  key(" gu")
  wait_for(function()
    return not s.refreshing and tree_status("empty.lua") == ""
  end, "Space g u did not refresh the tree")
  assert(s.filtered and tree.winid() == panel and not tree_text():find("clean.lua", 1, true))
  assert(tree_status("before.lua") == "" and tree_status("old timer.lua") == "")
  key("U")
end
key(" e")
assert(not tree.is_visible() and api.nvim_get_current_win() == win)
assert(not overlay():find("mira") and #warnings == 0, vim.inspect(warnings))
assert(vim.wo.signcolumn == original_column and not next(bubbles(session)))
do
  assert(vim.deep_equal(diff(session).removed, { { 0, "return 1" } }))
  vim.cmd.edit("clean.lua")
  no_diff(0)
  vim.cmd.edit("new.lua")
  local new = api.nvim_get_current_buf()
  assert(diff(new).added[1] and #diff(new).removed == 0, "Untracked file should be all green")
  assert(#diff(new).new_text == 0)
  do
    vim.cmd.edit("signature.go")
    local file = api.nvim_get_current_buf()
    local marks = diff(file)
    assert(vim.deep_equal(marks.old_text, { "string" }), vim.inspect(marks.old_text))
    assert(vim.deep_equal(marks.new_text, { { 3, "url.URL" } }), vim.inspect(marks.new_text))
    key(" go")
    assert(vim.bo.filetype == "review-overview")
    local function check_type(kind, group)
      assert(vim.fn.search("\\VreturnURL " .. kind .. ",", "cw") > 0)
      local text = vim.fn.getline(".")
      local first, last = text:find(kind, 1, true)
      api.nvim__inspect_cell(1, 0, 0)
      vim.cmd("redraw!")
      for i = first - 1, last + 1 do
        local name = (i >= first and i <= last) and group .. "Text" or group
        check_diff_color(0, i, text:sub(i, i), name)
      end
    end
    check_type("string", "ReviewDiffDelete")
    check_type("url.URL", "ReviewDiffAdd")
    key("q")
    assert(api.nvim_get_current_buf() == file)
    print("PASS: complete type changes in files and the overview")
  end
  do
    vim.cmd.edit("scroll.lua")
    local file = api.nvim_get_current_buf()
    local tick, scrolloff = api.nvim_buf_get_changedtick(file), vim.wo[win][0].scrolloff
    local function layout()
      vim.cmd.redraw()
      local reader = api.nvim_get_current_win()
      assert(reader ~= win and vim.bo.readonly)
      local pos = api.nvim_win_get_position(reader)
      local top = api.nvim_win_get_config(reader).row
      assert(
        pos[2] == api.nvim_win_get_position(win)[2]
          and api.nvim_win_get_width(reader) == api.nvim_win_get_width(win)
      )
      return top, api.nvim_win_get_height(reader)
    end
    key("60G0zzj")
    local start = layout()
    assert(start > 0 and vim.fn.getline(".") == "-- line 61")
    key("8j")
    assert(layout() == start - 8, "The file above the deletion stayed fixed")
    key("<C-e>")
    assert(layout() == start - 9 and vim.fn.getline(".") == "-- line 70")
    key("<C-y>")
    assert(layout() == start - 8 and vim.fn.getline(".") == "-- line 69")
    key("58j")
    local function full_window()
      local top, height = layout()
      assert(
        top == 0 and height == api.nvim_win_get_height(win),
        "Deleted rows scrolled in a separate window"
      )
      assert(vim.fn.getline(".") == "-- line 127" and vim.fn.line("w0") > 1)
    end
    full_window()
    local side = api.nvim_open_win(file, false, { win = win, split = "left", width = 30 })
    local bottom = api.nvim_open_win(file, false, { win = win, split = "below", height = 16 })
    api.nvim_exec_autocmds("WinResized", { group = "ReviewProject" })
    full_window()
    api.nvim_win_close(side, false)
    api.nvim_win_close(bottom, false)
    api.nvim_exec_autocmds("WinResized", { group = "ReviewProject" })
    full_window()
    local reader = api.nvim_get_current_win()
    key("Vjj ga")
    assert(vim.bo.buftype == "acwrite" and api.nvim_win_is_valid(reader))
    local function draft_position()
      local draft = api.nvim_win_get_config(0)
      local first = api.nvim_win_call(reader, function()
        return vim.fn.line("w0")
      end)
      local line = first + draft.row - api.nvim_win_get_config(reader).row - 1
      assert(api.nvim_buf_get_lines(api.nvim_win_get_buf(reader), line - 1, line, false)[1] == "-- line 129")
      assert(draft.col + draft.width == api.nvim_win_get_width(win))
    end
    draft_position()
    local split = api.nvim_open_win(file, false, { win = win, split = "left", width = 30 })
    api.nvim_exec_autocmds("WinResized", { group = "ReviewProject" })
    draft_position()
    api.nvim_win_close(split, false)
    key("<Esc>q")
    assert(not api.nvim_win_is_valid(reader) and api.nvim_get_current_win() == win)
    assert(
      vim.wo[win][0].scrolloff == scrolloff and vim.wo[win].cursorline,
      "Draft left the source cursor pinned"
    )
    key("60G0j")
    key("G")
    api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
    local _, height = layout()
    assert(vim.fn.getline(".") == "-- line 180" and height < api.nvim_win_get_height(win))
    assert(vim.fn.screenpos(win, 61, 1).row == api.nvim_win_get_position(win)[1] + height + 1)
    key("j")
    assert(api.nvim_get_current_buf() == file and vim.fn.line(".") == 61)
    key("k")
    assert(vim.fn.getline(".") == "-- line 180" and select(2, layout()) == height)
    key("ggk")
    assert(api.nvim_get_current_buf() == file and vim.fn.line(".") == 60)
    key("80G0zz")
    vim.cmd.redraw()
    local function removed_height()
      return api.nvim_win_text_height(win, { start_row = 80, end_row = 80 }).fill
    end
    assert(removed_height() == 2, "Unfocused deletion is clipped")
    local width = api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
    local next_line = vim.fn.screenpos(win, 81, 1)
    assert(vim.fn.screenstring(next_line.row - 1, next_line.col) == long_deleted:sub(width + 1, width + 1))
    key("j")
    local line = api.nvim_get_current_buf()
    assert(vim.wo.wrap and vim.fn.getline(".") == long_deleted and select(2, layout()) == 2)
    key("j")
    assert(api.nvim_get_current_buf() == line and vim.fn.col(".") == width + 1, "j skipped the continuation")
    key('"zyy')
    assert(vim.fn.getreg("z") == long_deleted .. "\n", "A display break changed the yanked text")
    key("j")
    assert(api.nvim_get_current_buf() == file and vim.fn.line(".") == 81)
    key("k")
    assert(vim.fn.getline(".") == long_deleted and vim.fn.col(".") == width + 1)
    key("k")
    assert(vim.fn.getline(".") == long_deleted and vim.fn.col(".") == 1)
    key("k")
    assert(api.nvim_get_current_buf() == file and vim.fn.line(".") == 80)
    vim.wo.wrap = false
    api.nvim_exec_autocmds("OptionSet", { group = "ReviewProject", pattern = "wrap" })
    assert(removed_height() == 1)
    key("j")
    assert(not vim.wo.wrap and select(2, layout()) == 1)
    key("k")
    vim.wo.wrap = true
    api.nvim_exec_autocmds("OptionSet", { group = "ReviewProject", pattern = "wrap" })
    assert(removed_height() == 2)
    key("60G0zzj76jj")
    assert(vim.fn.getline(".") == long_deleted and vim.fn.col(".") == width + 1)
    local narrow = api.nvim_open_win(file, false, { win = win, split = "left", width = 72 })
    api.nvim_exec_autocmds("WinResized", { group = "ReviewProject" })
    assert(vim.fn.getline(".") == long_deleted and vim.fn.col(".") == width + 1)
    assert(removed_height() == 3)
    key(" ga")
    assert(vim.bo.buftype == "acwrite" and require("review").current().gap.old == 137)
    key("<Esc>q")
    api.nvim_win_close(narrow, false)
    api.nvim_exec_autocmds("WinResized", { group = "ReviewProject" })
    assert(removed_height() == 2)
    assert(api.nvim_buf_get_changedtick(file) == tick and vim.wo[win][0].scrolloff == scrolloff)
    print("PASS: wrapped deleted lines, screen motions, yanks, nowrap and draft position after resize")
    print("PASS: scrolling and resizing a long deletion in both directions")
  end
  vim.cmd.edit("other.lua")
  local other = api.nvim_get_current_buf()
  assert(diff(other).added[1] and #diff(other).removed == 3)
  local function change(lines)
    api.nvim_buf_set_lines(other, 0, -1, false, lines)
    api.nvim_exec_autocmds("TextChanged", { buffer = other })
  end
  change({ "return 1" })
  assert(vim.deep_equal(diff(other).removed, { { 0, "-- obsolete" }, { 1, "-- old footer" } }))
  assert(vim.deep_equal(vim.tbl_map(tonumber, diff(other).numbers), { 1, 3 }))
  assert(not next(diff(other).added))
  key(" go")
  assert(vim.fn.search("^other\\.lua", "cw") > 0 and vim.fn.getline("."):find("-2", 1, true))
  header_color("other.lua", "Normal")
  assert(not vim.wo.winbar:find("viewed") and vim.fn.maparg(" gv", "n") == "")
  key("q")
  key("ggk")
  assert(vim.bo.readonly and vim.fn.getline(".") == "-- obsolete", "k skipped the leading deletion")
  key("j")
  assert(api.nvim_get_current_buf() == other and vim.fn.line(".") == 1)
  key("j")
  assert(vim.bo.readonly and vim.fn.getline(".") == "-- old footer", "j skipped the trailing deletion")
  key("k")
  assert(api.nvim_get_current_buf() == other and vim.fn.line(".") == 1)
  change({ "return 3" })
  do
    local tick = api.nvim_buf_get_changedtick(other)
    key("k")
    assert(vim.fn.getline(".") == "-- old footer")
    key("kVk ga")
    assert(vim.bo.buftype == "acwrite", "Could not start a deleted range draft")
    key("ADeleted pair<Esc>")
    vim.cmd.write()
    wait_for(function()
      return api.nvim_get_current_buf() == other
    end, "Closing deleted code draft")
    local s = require("review").current()
    local thread = s.threads[#s.threads]
    assert(thread.side == "LEFT" and thread.line == 2 and thread.start_line == 1)
    key(" gu")
    wait_for(function()
      return not s.refreshing
    end, "Refreshing a deleted range")
    assert(s.threads[#s.threads].side == "LEFT")
    assert(not next(bubbles(other)), "A LEFT note marked live code")
    key("kk")
    assert(vim.fn.getline("."):find("Deleted pair"), "Misplaced deleted discussion")
    key("za")
    assert(vim.fn.getline("."):find("L1–L2"), "Missing folded range on " .. vim.fn.getline("."))
    key("zaq")
    choose("kk", "edit")
    assert(vim.fn.getline(".") == "Deleted pair")
    key("A edited<Esc>")
    vim.cmd.write()
    wait_for(function()
      return api.nvim_get_current_buf() == other
    end, "Closing old edit")
    key("kk")
    assert(vim.fn.getline("."):find("Deleted pair edited"))
    key("q")
    delete_pending("kk")
    assert(api.nvim_buf_get_changedtick(other) == tick and vim.fn.getline(1) == "return 3")
  end
  change({ "-- obsolete", "return 1", "-- old footer" })
  no_diff(other)
  change({ "return 2" })
  assert(
    vim.deep_equal(diff(other).old_text, { "1" }) and vim.deep_equal(diff(other).new_text, { { 1, "2" } })
  )
  key("kk")
  assert(vim.fn.getline(".") == "return 1")
  -- Headless Neovim draws floats on separate grids. Show the same buffer on the main grid to read its colors.
  local mirror = api.nvim_open_win(0, false, { win = win, split = "below", height = 4, style = "minimal" })
  -- The first inspection enables highlight tracking and invalidates the grid's color IDs.
  api.nvim__inspect_cell(1, 0, 0)
  vim.cmd("redraw!")
  check_diff_color(mirror, 2, "e", "ReviewDiffDelete")
  check_diff_color(mirror, 8, "1", "ReviewDiffDeleteText")
  api.nvim_win_close(mirror, true)
  key("q")
  api.nvim_set_current_buf(session)
  key(" gr")
  no_diff(new)
  no_diff(other)
  no_diff(session)
  key(" gr")
  wait_for(function()
    return diff(session).added[1]
  end, "Missing diff after reopening branch review")
  print("PASS: merge base, new and modified files, deletion at both ends, live edits and cleanup")
end
do
  local scratch = api.nvim_create_buf(false, true)
  local old = { '\tlabel := "👋🏾 żółć" + 10', "return result.Err()" }
  local new = { '\tlabel := "👋🏾 żółw" + 20', "log(result)", "return result" }
  local state = {
    demo = true,
    diffs = {},
    files = { example = "M" },
    before = { example = table.concat(old, "\n") .. "\n" },
  }
  api.nvim_buf_set_lines(scratch, 0, -1, false, new)
  require("review.diff").draw(state, scratch, "example")
  local marks = diff(scratch)
  assert(not next(marks.syntax), "A buffer without a language should retain the plain diff")
  assert(vim.deep_equal(vim.tbl_map(tonumber, marks.numbers), { 1, 2 }))
  local displayed = (" "):rep(vim.bo[scratch].tabstop) .. old[1]:sub(2)
  assert(vim.deep_equal(marks.removed, { { 0, displayed }, { 0, old[2] } }))
  assert(vim.deep_equal(marks.old_text, { "żółć", "10", ".Err()" }), vim.inspect(marks.old_text))
  assert(vim.deep_equal(marks.new_text, { { 1, "żółw" }, { 1, "20" } }), vim.inspect(marks.new_text))
  do
    local function compare(before, after)
      state.files.tokens = "M"
      state.before.tokens = before .. "\n"
      api.nvim_buf_set_lines(scratch, 0, -1, false, { after })
      require("review.diff").draw(state, scratch, "tokens")
      return diff(scratch)
    end
    local edits = compare("local id = current_user + 10.25", "local id = current_users + 10.75")
    assert(vim.deep_equal(edits.old_text, { "current_user", "10.25" }))
    assert(vim.deep_equal(edits.new_text, { { 1, "current_users" }, { 1, "10.75" } }))
    local calls = compare("notify(previous, count)", "discard(buffer, force)")
    assert(#calls.old_text == 0 and #calls.new_text == 0, "Matched unrelated calls by punctuation")
    local scattered = compare("draw(r.x, r.y, r.width, r.height)", "draw(r.left, r.top, r.w, r.h)")
    assert(#scattered.old_text == 0 and #scattered.new_text == 0, "Too many separate highlights")
    local blank = compare("  ", "return result")
    assert(#blank.old_text == 0 and #blank.new_text == 0)
  end
  do
    state.files.prose = "M"
    state.before.prose =
      "// Service starts hosted Checkout sessions for an organization's first paid subscription.\n"
    api.nvim_buf_set_lines(scratch, 0, -1, false, {
      "type topUpPortal interface {",
      "  CreateTopUp()",
      "}",
      "",
      "// Service uses Stripe Checkout for first purchases and the Stripe Billing Portal for top-ups.",
    })
    require("review.diff").draw(state, scratch, "prose")
    local rewrite = diff(scratch)
    assert(#rewrite.removed == 1 and rewrite.added[5])
    assert(
      #rewrite.old_text == 0 and #rewrite.new_text == 0,
      "A rewritten sentence got scattered letter highlights"
    )
    state.files.words = "M"
    state.before.words = "// Service starts an existing checkout before the session expires.\n"
    api.nvim_buf_set_lines(scratch, 0, -1, false, {
      "// Service creates a replacement checkout before the session expires.",
    })
    require("review.diff").draw(state, scratch, "words")
    local wording = diff(scratch)
    assert(vim.deep_equal(wording.old_text, { "starts an existing" }), vim.inspect(wording.old_text))
    assert(
      vim.deep_equal(wording.new_text, { { 1, "creates a replacement" } }),
      vim.inspect(wording.new_text)
    )
  end
  api.nvim_buf_set_lines(scratch, 0, -1, false, { old[1], "return result." .. string.rep("x", 4096) })
  require("review.diff").draw(state, scratch, "example")
  local wide = diff(scratch)
  assert(wide.added[2] and #wide.removed == 1 and #wide.old_text == 0 and #wide.new_text == 0)
  api.nvim_buf_set_lines(scratch, 0, -1, false, old)
  require("review.diff").draw(state, scratch, "example")
  no_diff(scratch)
  do
    local original = { "package demo", "/* block", "return 123", "*/", "var name = 42" }
    state.files.context = "M"
    state.before.context = table.concat(original, "\n") .. "\n"
    api.nvim_buf_set_lines(scratch, 0, -1, false, { "package demo", "/* block", "*/", "var name = 43" })
    local function highlight_as(ft)
      api.nvim_buf_call(scratch, function()
        vim.cmd("noautocmd setlocal filetype=" .. ft)
      end)
      require("review.diff").draw(state, scratch, "context")
      return diff(scratch)
    end
    local plain = highlight_as("review_missing_parser")
    assert(not next(plain.syntax) and plain.removed[1][2] == "return 123")
    local highlighted = highlight_as("go")
    assert(highlighted.syntax["@comment.go"] == "return 123", "Lost the start of the block comment")
    assert(highlighted.syntax["@number.go"] == "42" and highlighted.old_text[1] == "42")
    assert(vim.deep_equal(highlighted.new_text, { { 4, "43" } }))
    assert(vim.deep_equal(highlighted.removed, plain.removed))
    api.nvim_buf_set_lines(scratch, 0, 0, false, { "// moved" })
    require("review.diff").draw(state, scratch, "context")
    assert(vim.deep_equal(diff(scratch).syntax, highlighted.syntax), "Lost syntax after moving a hunk")
    highlight_as("")
    print("PASS: deleted code, multiline Tree-sitter context, whole numbers and missing parser")
  end
  api.nvim_set_current_buf(scratch)
  local original_width = vim.wo.numberwidth
  state.files.large = "M"
  state.before.large = ("old\n"):rep(1005)
  vim.cmd.redraw()
  require("review.diff").draw(state, scratch, "large")
  vim.cmd.redraw()
  local numbers = diff(scratch).numbers
  assert(tonumber(numbers[1005]) == 1005 and #numbers[1] == #numbers[1005])
  assert(#numbers[1] == vim.fn.getwininfo(win)[1].textoff, "A large deletion moved the deleted code")
  require("review.diff").clear(state)
  assert(vim.wo.numberwidth == original_width)
  api.nvim_set_current_buf(session)
  api.nvim_buf_delete(scratch, { force = true })
  print("PASS: original line numbers, tabs, gutter width and large deletions")
  print("PASS: token highlights, Unicode, multiple edits, inserted line and removed suffix")
end
key(" ga")
key("AStandalone draft<Esc>")
vim.cmd.write()
wait_for(function()
  return api.nvim_get_current_buf() == session
end, "Closing standalone draft")
assert(bubbles(session)[vim.fn.line(".")] == signs[7] and vim.wo.signcolumn == "auto:1-2")
do
  local line = vim.fn.line(".")
  local s = require("review").current()
  api.nvim_buf_set_lines(session, 0, 0, false, { "-- extra line during review" })
  key(" gu")
  wait_for(function()
    return not s.refreshing
  end, "Local refresh timed out")
  assert(bubbles(session)[line + 1] == signs[7], "Refresh lost an unsaved source edit above the draft")
  api.nvim_buf_set_lines(session, 0, 1, false, {})
  api.nvim_win_set_cursor(win, { line, 0 })
  require("review.ui").draw(s, session)
end
key(" gr")
assert(not tree.is_visible() and bubbles(session)[vim.fn.line(".")] == signs[7])
key(" gp")
assert(vim.fn.getline(2):find("Standalone draft"), "No local draft preview on a branch without a PR")
key("q")
key(" gr")
wait_for(function()
  return overlay(session):find("Standalone draft")
end, "Branch draft missing when review reopened")
choose("j", "edit")
key('"_dd')
vim.cmd.write()
wait_for(function()
  return api.nvim_get_current_buf() == session
end, "Deleting standalone draft")
assert(not next(bubbles(session)) and vim.wo.signcolumn == original_column, overlay(session))
key(" gr")
scenario = "failure"
key(" gr")
wait_for(function()
  return #warnings > 0
end, "Missing auth warning")
assert(warnings[#warnings]:find("HTTP 401") and not tree.is_visible())
key(" gr")
scenario = "missing"
key(" gr")
wait_for(function()
  return warnings[#warnings]:find("merge base unavailable") and #review_marks() == 2
end, "A missing PR base should keep discussions available and explain the missing diff")
no_diff(session)
key(" gr")
scenario = "delay"
key(" gr")
key(" gr")
deferred({ code = 1, stderr = "no pull requests found for branch main" })
vim.wait(100)
assert(not tree.is_visible() and vim.deep_equal(map(" ga"), previous[" ga"]))
vim.system, vim.notify = system, notify
vim.cmd.cd(root)
api.nvim_set_current_buf(buf)
source()
assert(text() == pending and vim.deep_equal(disk, vim.fn.readfile(path)))
print("PASS: PR detection, paginated threads, existing tree, branch fallback, auth failure and cancellation")

vim.cmd.ReviewDemo()
local go = api.nvim_get_current_buf()
local demo = require("review.sample").root
assert(api.nvim_buf_get_name(go) == demo .. "/session.go" and vim.fn.getcwd() == demo)
assert(vim.bo.buftype == "" and vim.bo.filetype == "go" and vim.fn.expand("<cword>") == "idleTimeout")
local go_tick = api.nvim_buf_get_changedtick(go)
wait_for(function()
  local gopls = vim.lsp.get_clients({ bufnr = go, name = "gopls" })[1]
  return gopls and map("gd").callback and definition(gopls, "policy.go")
end, "gopls did not resolve idleTimeout")
assert(vim.treesitter.highlighter.active[go] and vim.treesitter.get_parser(go):lang() == "go")
assert(overlay(go):find("@mira") and overlay(go):find("ReviewPending") and overlay(go):find("ReviewFold"))
do
  local s = require("review").current()
  local threads = s.threads
  key("zc gu")
  assert(s.threads ~= threads and not overlay(go):find("@leo"), "Demo refresh lost the discussion fold")
  key("zo")
  assert(overlay(go):find("@leo"))
end
assert(not tree.is_visible(), "The Go demo opened the tree")
do
  local changes = diff(go)
  assert(changes.added[8] and changes.added[12] and changes.added[13] and not changes.added[9])
  assert(#changes.removed > 0 and changes.removed[1][2]:find("remaining :="))
  assert(vim.deep_equal(vim.tbl_map(tonumber, changes.numbers), { 8, 10 }))
  assert(changes.syntax["@keyword.conditional.go"] == "case")
  assert(changes.syntax["@number.go"] == "0")
  assert(changes.syntax["@function.method.call.go"] == "Sub")
  assert(changes.syntax["@variable.go"]:find("lastActive", 1, true))
  assert(vim.deep_equal(changes.old_text, { "- now", "lastActive" }), "Syntax lost the changed spans")
  do
    local cursor = api.nvim_win_get_cursor(0)
    local source_win = api.nvim_get_current_win()
    assert(vim.wo.cursorline)
    key("9G0j")
    assert(vim.bo.readonly and vim.fn.getline("."):find("case remaining < 0:"))
    assert(not vim.wo[source_win].cursorline, "Deleted row left the source cursor line highlighted")
    assert(not vim.wo.cursorline, "Cursor line masks the changed spans")
    key("j")
    assert(api.nvim_get_current_buf() == go and vim.fn.line(".") == 10)
    assert(vim.wo.cursorline, "Leaving the deleted row lost the source cursor line")
    key("k")
    assert(vim.bo.readonly and vim.fn.getline("."):find("case remaining < 0:"))
    assert(not vim.wo[source_win].cursorline)
    key("k")
    assert(api.nvim_get_current_buf() == go and vim.fn.line(".") == 9)
    assert(vim.wo.cursorline)
    vim.wo.cursorline = false
    key("jq")
    assert(api.nvim_get_current_win() == source_win and not vim.wo.cursorline, "Changed nocursorline on exit")
    vim.wo.cursorline = true
    key(" ga")
    key("AReview the switch<Esc>")
    vim.cmd.write()
    wait_for(function()
      return api.nvim_get_current_buf() == go
    end, "Closing adjacent draft")
    key("jj")
    assert(vim.fn.getline("."):find("Review the switch"))
    key("j")
    assert(vim.bo.readonly and vim.fn.getline("."):find("case remaining < 0:"))
    key("k")
    assert(vim.fn.getline("."):find("Review the switch"))
    key("q")
    delete_pending("j")
    assert(api.nvim_buf_get_changedtick(go) == go_tick)
    api.nvim_win_set_cursor(0, cursor)
  end
  assert(vim.wo.number and vim.wo.relativenumber, "Changed the profile's relative numbers")
  local function aligned()
    return #diff(go).numbers[1] == vim.fn.getwininfo(api.nvim_get_current_win())[1].textoff
  end
  assert(aligned())
  vim.diagnostic.set(diagnostics, go, {
    { lnum = 7, col = 0, message = "Widen gutter", severity = vim.diagnostic.severity.ERROR },
  }, { signs = true, underline = false, virtual_text = false })
  vim.cmd.redraw()
  wait_for(aligned, "Deleted lines shifted when diagnostics widened the gutter")
  vim.diagnostic.reset(diagnostics, go)
  vim.cmd.redraw()
  wait_for(aligned, "Deleted lines shifted when the diagnostic cleared")
  local after_assignment = vim.tbl_filter(function(part)
    return part[1] > 8
  end, changes.new_text)
  assert(vim.deep_equal(after_assignment, { { 10, "=" } }), "Only the new = should stand out after line 8")
  for _, group in ipairs({ "ReviewDiffAdd", "ReviewDiffDelete" }) do
    local normal = api.nvim_get_hl(0, { name = group }).bg
    local strong = api.nvim_get_hl(0, { name = group .. "Text" }).bg
    assert(normal and strong and normal ~= strong)
  end
end
local go_win = api.nvim_get_current_win()
do
  local start = api.nvim_win_get_cursor(go_win)
  local function status()
    return api.nvim_eval_statusline(vim.wo.statusline, { maxwidth = vim.o.columns }).str
  end
  local function refresh()
    require("lualine").refresh({ place = { "statusline" }, scope = "window", force = true })
  end
  key("10G$")
  refresh()
  local source = status()
  assert(source:find("58%%") and source:find("10:21"), source)
  for _, keys in ipairs({ "j", " gp", " ga<Esc>" }) do
    key(keys)
    assert(api.nvim_get_current_win() ~= go_win)
    assert(status() == source, "Review statusline changed on entry with " .. keys .. ": " .. status())
    refresh()
    assert(status() == source, "Review statusline lost the source position after refresh")
    key("q")
    assert(api.nvim_get_current_win() == go_win and status() == source)
  end
  key("9G0")
  refresh()
  key("k")
  assert(status():find("47%%") and status():find("8:"), "Statusline missed the anchor from below")
  local anchor_status = status()
  key("kk")
  refresh()
  assert(status() == anchor_status, "Moving within a thread changed the file position")
  key("q")
  refresh()
  assert(status():find("52%%") and status():find("9:"), "Statusline did not return to the file")
  api.nvim_win_set_cursor(go_win, start)
  print("PASS: review windows keep the source statusline on entry, movement and refresh")
end
do
  local plugin = require("lazy.core.config").plugins["review.nvim"]
  assert(vim.tbl_contains(plugin.dependencies, "md-render.nvim"), "Review lost its Markdown dependency")
  local start = api.nvim_win_get_cursor(go_win)
  vim.cmd.edit("session_test.go")
  local test = api.nvim_get_current_buf()
  local tick_before = api.nvim_buf_get_changedtick(test)
  wait_for(function()
    return overlay(test):find("ReviewDiagram")
  end, "Expected an inline diagram in the Go test")
  for _, group in ipairs({ "ReviewBold", "ReviewCode", "ReviewImage", "ReviewHeading", "ReviewDiagram" }) do
    assert(overlay(test):find(group) and api.nvim_get_hl(0, { name = group }).fg, group)
  end
  key("8G0j")
  local function reader()
    return table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  end
  local shown = reader()
  assert(shown:find("Active.-Expiring.-Expired") and shown:find("─") and shown:find("│"), shown)
  assert(shown:find("▧ session%-expired.png") and not shown:find("preview"))
  assert(not shown:find("flowchart") and not shown:find("[`#*]"), shown)
  assert(shown:find("󰄲%s+Warn") and shown:find("󰄱%s+Keep"), shown)
  key("za")
  assert(api.nvim_buf_line_count(0) == 1 and reader():find("Idle timeout") and not reader():find("#"))
  key("za")
  assert(reader() == shown)
  key("q")
  key(" gp")
  wait_for(function()
    return reader():find("│ Active ") and reader():find("▧ session%-expired")
  end, "The peek did not refresh after the diagram finished")
  key("q")
  key("9G0 ga")
  local raw = { "**A** `short` note", "```mermaid", "flowchart LR", "  X --> Y", "```" }
  api.nvim_buf_set_lines(0, 0, -1, false, raw)
  vim.cmd.write()
  wait_for(function()
    return api.nvim_get_current_buf() == test
  end, "Saving Markdown did not close the editor")
  key("j")
  wait_for(function()
    return reader():find("A short note") and reader():find("│ X ") and not reader():find("flowchart")
  end, "The active reader did not refresh after the diagram finished")
  choose("G", "edit")
  assert(vim.deep_equal(api.nvim_buf_get_lines(0, 0, -1, false), raw), "Edit lost Markdown source")
  key("q")
  assert(api.nvim_buf_get_changedtick(test) == tick_before)
  local function assert_selected(buf)
    local win = api.nvim_get_current_win()
    local bar = api.nvim_eval_statusline(vim.o.tabline, { use_tabline = true, highlights = true })
    local name = vim.fn.fnamemodify(api.nvim_buf_get_name(buf), ":t")
    assert(
      vim.iter(bar.highlights):any(function(span)
        return span.group == "BufferLineBufferSelected" and vim.startswith(bar.str:sub(span.start + 1), name)
      end),
      "Bufferline lost the selected file " .. name
    )
    assert(api.nvim_get_current_win() == win, "Rendering the tabline moved focus")
  end
  local function switch(keys, direction, expected)
    local source_buf = api.nvim_get_current_buf()
    key(keys)
    local float = api.nvim_get_current_win()
    assert(api.nvim_win_get_config(float).relative ~= "", "Expected a review float")
    assert_selected(source_buf)
    key(direction)
    assert(api.nvim_get_current_win() == go_win, direction .. " opened a file in the review float")
    assert(api.nvim_get_current_buf() == expected, direction .. " cycled from the wrong buffer")
    assert(not api.nvim_win_is_valid(float), "Comment window remained open")
    assert_selected(expected)
  end
  switch("8G0j", "H", go)
  switch("9G0k", "L", test)
  switch("8G0 gp", "H", go)
  switch("8G0 gp", "L", test)
  switch("8G0 ga<Esc>", "H", go)
  switch("8G0 ga<Esc>", "L", test)
  key("9G0 ga")
  key("AHello Leo<Esc>")
  local draft, draft_win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  key("H")
  assert(api.nvim_get_current_win() == go_win and api.nvim_get_current_buf() == go)
  assert(api.nvim_win_get_config(draft_win).hide and vim.bo[draft].modified)
  assert_selected(go)
  key("L")
  wait_for(function()
    return api.nvim_get_current_win() == draft_win and not api.nvim_win_get_config(draft_win).hide
  end, "Draft did not return with its source file")
  assert_selected(test)
  assert(vim.fn.getline(1) == "Hello Leo" and vim.bo.modified)
  key("u")
  assert(vim.fn.getline(1) == "", "Switching buffers lost draft undo history")
  key("<C-r>")
  assert(vim.fn.getline(1) == "Hello Leo")
  key("q")
  assert(not api.nvim_buf_is_valid(draft) and not overlay(test):find("Hello Leo"))
  print("PASS: Bufferline selection and H/L follow the source file in comments, peeks and drafts")
  vim.cmd.edit("session.go")
  api.nvim_win_set_cursor(go_win, start)
  print("PASS: Markdown, inline Mermaid, images, folding and raw draft edits in the Go demo")
end
do
  local function render(body, width)
    local doc = require("review.markdown").render({ body = body }, width or 80)
    wait_for(function()
      return not doc.pending
    end, "Mermaid renderer did not finish")
    local rows, highlights = {}, {}
    for i, chunks in ipairs(doc.rows) do
      rows[i] = ""
      for _, chunk in ipairs(chunks) do
        rows[i] = rows[i] .. chunk[1]
        highlights[chunk[2]] = true
      end
    end
    return table.concat(rows, "\n"), highlights, doc.images
  end
  local md, groups, images = render([=[> _Why_ ~~now~~ [docs](https://example.org)
`![literal](session-expired.png)`
```go
if x < 42 { return y }
// ![literal](session-expired.png)
```
<img src="https://example.org/status.png">]=])
  assert(md:find("│ Why now docs", 1, true) and md:find("![literal]", 1, true), md)
  assert(groups.ReviewQuote and groups.ReviewItalic and groups.ReviewStrike and groups.ReviewLink)
  assert(groups["@number.go"] and groups["@keyword.conditional.go"], md)
  assert(#images == 1 and images[1].target == "https://example.org/status.png")
  local inline, _, photos =
    render([=[**See** <img src="https://example.org/1.png"> and ![two](session-expired.png)]=])
  assert(inline == "See ▧ image and ▧ two" and #photos == 2, inline)
  assert(photos[1].target == "https://example.org/1.png" and photos[2].name == "two")
  local formatted = render("| Name | Status |\n|---|---|\n| test | done |")
  assert(formatted:find("│") and formatted:find("─") and formatted:find("test"), formatted)
  local function diagram(body, width)
    return render("```mermaid\n" .. body .. "\n```", width)
  end
  local stack = diagram("flowchart LR\n  A[開始] --> B[End]", 10)
  assert(stack:find("▼") and stack:find("開始"), stack)
  assert(
    vim.fn.strdisplaywidth(stack:match("([^\n]*開始[^\n]*)"))
      == vim.fn.strdisplaywidth(stack:match("^[^\n]+")),
    stack
  )
  local branches = diagram("graph TD\n A --> B{Check}\n B -->|Yes| C\n B -->|No| D")
  assert(
    branches:find("Check") and branches:find("Yes") and branches:find("No") and branches:find("▼"),
    branches
  )
  assert(select(2, branches:gsub("Check", "")) == 1, "Branching node should appear only once")
  local cycle = diagram("graph TD; A-->B; B-->A;")
  assert(cycle:find("A.-▲.-▼.-B"), cycle)
  local separate = diagram("flowchart LR\n A --> B\n C[Separate]")
  assert(separate:find("Separate"), separate)
  local sequence = diagram("sequenceDiagram\n Alice->>Bob: Ping\n Bob-->>Alice: Pong")
  assert(sequence:find("Alice.-Bob.-Ping.-Pong") and sequence:find("▶") and sequence:find("◀"), sequence)
  local state = diagram("stateDiagram-v2\n [*] --> Active\n Active --> Expiring")
  assert(state:find("▼") and not state:find("0"), state)
  local combined = render([=[```mermaid
classDiagram
  class Session {
    +Check()
  }
```
Between diagrams
```mermaid
graph LR
  First --> Last
```]=])
  assert(
    combined:find("Session.-Check.-Between diagrams.-First.-Last") and not combined:find("classDiagram"),
    combined
  )
  for _, body in ipairs({
    "flowchart LR\n  A -->",
    'pie\n  "A": 1',
    "flowchart LR\n  A[very long node] --> B",
  }) do
    local fallback, hl = diagram(body, body:find("very long") and 9 or 80)
    assert(not hl.ReviewDiagram and fallback:find(body:match("[^\n]+$"), 1, true), fallback)
  end
  print("PASS: Markdown spans, code, literal images, text diagrams, narrow windows and source fallback")
end
do
  local markdown = require("review.markdown")
  local comment = { body = "```mermaid\nflowchart LR\n A --> B\n```" }
  local spawn, notify = vim.system, vim.notify_once
  local calls, warning = 0, nil
  vim.system = function(cmd, opts, callback)
    if cmd[1] ~= "bun" then
      return spawn(cmd, opts, callback)
    end
    calls = calls + 1
    assert(cmd[2] == "--no-install" and opts.cwd == vim.fs.dirname(demo))
    callback({ code = 1, stderr = "test renderer unavailable" })
  end
  vim.notify_once = function(message)
    warning = message
  end
  local doc = markdown.render(comment, 80)
  assert(markdown.render(comment, 80) == doc)
  wait_for(function()
    return not doc.pending
  end, "A failed Mermaid process left the document pending")
  vim.system, vim.notify_once = spawn, notify
  assert(calls == 1 and warning:find("test renderer unavailable", 1, true))
  assert(doc.rows[2][1][1]:find("A --> B", 1, true), "Renderer failure hid the source")
  assert(markdown.render(comment, 80) == doc, "A redraw retried the same failed diagram")
  print("PASS: one job per comment and readable source on renderer failure")
end
key(" e")
wait_for(function()
  return tree_status("session.go") == "" and vim.wo[tree.winid()].winbar:find("U filter")
end, "The tree did not show review markers when opened manually")
local files, sidebar = tree_text()
assert(tree_status("session_test.go") == "" and not tree_status("policy.go"), files)
assert(files:find("policy.go", 1, true) and not files:find("preview.bash", 1, true), files)
assert(not files:find("  Deleted", 1, true) and tree_status("expired.go") == "", files)
assert(files:find("expired.go", 1, true) < files:find("go.mod", 1, true), files)
assert(tree_highlight("expired.go", "ReviewTreeDeleted") == "expired.go")
do
  local icon, group = require("nvim-web-devicons").get_icon("expired.go", nil, { default = true })
  local function icon_column(name)
    local b = api.nvim_win_get_buf(sidebar)
    for row, line in ipairs(api.nvim_buf_get_lines(b, 0, -1, false)) do
      local col = line:find(icon .. " " .. name, 1, true)
      if col then
        local column = vim.fn.screenpos(sidebar, row, col).col
        assert(column > 0, "Offscreen icon for " .. name)
        return column
      end
    end
    error("No file icon for " .. name)
  end
  vim.cmd.redraw()
  local column = icon_column("policy.go")
  for _, name in ipairs({ "session.go", "session_test.go", "expired.go" }) do
    assert(icon_column(name) == column, name .. " is misaligned with unchanged files")
  end
  assert(tree_highlight("session.go", group) == icon)
  assert(tree_highlight("session_test.go", group) == icon)
  assert(tree_highlight("expired.go", group) == icon)
  assert(tree_highlight("session_test.go", "ReviewTreeAdded") == "session_test.go")
  assert(not tree_highlight("session.go", "ReviewTreeAdded"))
  assert(
    api.nvim_get_hl(0, { name = "ReviewTreeAdded" }).fg == api.nvim_get_hl(0, { name = "GitSignsAdd" }).fg
  )
end
local removed_style = api.nvim_get_hl(0, { name = "ReviewTreeDeleted", link = false })
assert(
  removed_style.strikethrough
    and removed_style.fg == api.nvim_get_hl(0, { name = "GitSignsDelete", link = false }).fg
)
print(
  "PASS: aligned status and file icons, additions, deletions, modifications, renames, filtering and cleanup"
)
api.nvim_set_current_win(sidebar)
key("U")
wait_for(function()
  return not tree_text():find("policy.go", 1, true)
end, "U did not hide policy.go")
key("U")
assert(tree_text():find("policy.go", 1, true))
api.nvim_set_current_win(go_win)
key("gd")
wait_for(function()
  return api.nvim_buf_get_name(0) == demo .. "/policy.go"
end, "gd did not open policy.go")
no_diff(0)
assert(vim.wo.signcolumn == original_column and not next(bubbles(0)))
key("<C-o>")
wait_for(function()
  return api.nvim_get_current_buf() == go and overlay(go):find("session%-expired")
end, "Ctrl-o did not return to the Go thread")
local anchor = vim.fn.line(".")
local function fold_rows(line)
  local rows, borders = {}, {}
  for _, mark in
    ipairs(
      api.nvim_buf_get_extmarks(
        go,
        ns,
        { line - 1, 0 },
        { line - 1, -1 },
        { details = true, type = "virt_lines" }
      )
    )
  do
    assert(mark[4].virt_lines_leftcol, "The review border needs the gutter")
    for _, row in ipairs(mark[4].virt_lines) do
      local border = table.remove(row, 1)
      assert(border[1]:match("│ $"))
      table.insert(borders, border[2])
      assert(vim.fn.strdisplaywidth(border[1]) == vim.fn.getwininfo(go_win)[1].textoff)
      assert(vim.deep_equal(table.remove(row), { "", "ReviewBlock" }), "Incomplete comment background")
      assert(row[1][2] == "ReviewBlock")
      for i = 2, #row do
        local style = row[i][2]
        assert(style[1] == "ReviewBlock", "Comment text lost its background")
        row[i][2] = style[2]
      end
      table.insert(rows, row)
    end
  end
  return rows, borders
end
local function group_text(row, group)
  for _, chunk in ipairs(row) do
    if chunk[2] == group then
      return chunk[1]
    end
  end
end
local function assert_folds(closed)
  local icons = bubbles(go)
  for _, line in ipairs({ anchor, anchor + 2, anchor + 4 }) do
    local rows, borders = fold_rows(line)
    for i, row in ipairs(rows) do
      assert(color(borders[i]) == color(icons[line]), "Border and icon colors differ on line " .. line)
      assert(row[1][1]:match("^%s*$"), "Only source indentation should precede review text")
    end
    assert((group_text(rows[1], "ReviewFold") ~= nil) == closed, "Unexpected fold state at " .. line)
    if line == anchor + 4 then
      assert(color(icons[line]) == yellow and color(borders[1]) == yellow)
      assert(group_text(rows[1], "ReviewPending") == "  ◇ pending")
    end
    local body = line == anchor and "Can we warn"
      or line == anchor + 2 and "The new test"
      or "Should we return"
    if closed then
      assert(#rows == 1, "A folded discussion should take one row")
      local preview = rows[1][#rows[1]]
      local style = api.nvim_get_hl(0, { name = preview[2], link = false })
      assert(preview[1]:find(body, 1, true), "Missing folded text for " .. body)
      assert(style.italic and style.fg == color("ReviewTime"), "Expected italic timestamp gray for " .. body)
    else
      assert(group_text(rows[1], "ReviewAuthor") and not group_text(rows[2], "ReviewAuthor"))
      assert(not vim.inspect(rows[1]):find(body), "Header includes body text")
      assert(rows[1][1][1] == rows[2][1][1], "Header and body use different indentation")
      assert(group_text(rows[2], "ReviewComment"):find(body, 1, true), "Expected white text for " .. body)
    end
  end
end
local function assert_dividers(expected)
  local count = 0
  local info = vim.fn.getwininfo(go_win)[1]
  local indent = api.nvim_buf_get_lines(go, anchor - 1, anchor, false)[1]:match("^%s*")
  for i, row in ipairs(fold_rows(anchor)) do
    if group_text(row, "ReviewDivider") then
      count = count + 1
      if group_text(row, "ReviewDivider") == "↳ " then
        assert(group_text(row, "ReviewAuthor") and row[#row][1]:find("^ ─"), "Incomplete reply header")
      end
      local text = table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
      end, row))
      assert(vim.fn.strdisplaywidth(text) == info.width - info.textoff - 1, "Misaligned review divider")
      assert(
        i > 1 and vim.fn.strdisplaywidth(row[1][1]) == vim.fn.strdisplaywidth(indent),
        "Divider lost the source indent"
      )
    end
  end
  assert(count == expected, "Expected " .. expected .. " dividers, got " .. count)
end
assert_dividers(1)
local open_rows = fold_rows(anchor)
local saved_view = api.nvim_win_get_cursor(go_win)
key("za")
assert(#fold_rows(anchor) == 1 and group_text(fold_rows(anchor)[1], "Comment"), "za lost the muted preview")
for _, group in ipairs({ "ReviewAuthor", "ReviewTime" }) do
  assert(group_text(fold_rows(anchor)[1], group) == group_text(open_rows[1], group), group)
end
do
  local width = api.nvim_win_get_width(go_win)
  api.nvim_win_set_width(go_win, 48)
  api.nvim_exec_autocmds("WinResized", { group = "ReviewProject" })
  local rows = fold_rows(anchor)
  assert(#rows == 1 and group_text(rows[1], "Comment"):find("Can we.*…$"), "Narrow fold lost the preview")
  local summary = ""
  for _, chunk in ipairs(rows[1]) do
    summary = summary .. chunk[1]
  end
  local win = vim.fn.getwininfo(go_win)[1]
  assert(vim.fn.strdisplaywidth(summary) <= win.width - win.textoff, "Folded preview extends past the window")
  api.nvim_win_set_width(go_win, width)
  api.nvim_exec_autocmds("WinResized", { group = "ReviewProject" })
end
key("zczozo")
assert(
  vim.deep_equal(fold_rows(anchor), open_rows),
  "Opening the discussion did not restore its text and highlights"
)
assert(vim.deep_equal(api.nvim_win_get_cursor(go_win), saved_view))
key("jG")
local discussion_win = api.nvim_get_current_win()
local reply = vim.fn.line(".")
key("zR")
assert(
  vim.fn.line(".") == reply and vim.fn.getline("."):find("preserve any unsaved"),
  "zR moved off an open reply"
)
key("za")
assert(
  api.nvim_get_current_win() == discussion_win and vim.fn.line("$") == 1 and vim.fn.getline("."):find("@mira")
)
assert(api.nvim_win_get_height(discussion_win) == 1)
assert(vim.wo.cursorline and not vim.wo.wrap, "Folding changed the reader highlight or wrapping")
key("za")
assert(vim.fn.line("$") == #open_rows and api.nvim_win_get_height(discussion_win) == #open_rows)
for _, keys in ipairs({ "zM", "zm" }) do
  key(keys)
  assert_folds(true)
  key(keys == "zM" and "zR" or "zr")
  assert_folds(false)
  assert(api.nvim_get_current_win() == discussion_win and vim.fn.getline("."):find("@mira"))
end
key("q")
assert(api.nvim_get_current_win() == go_win and vim.deep_equal(api.nvim_win_get_cursor(go_win), saved_view))
key("zM")
assert_folds(true)
key("zR")
assert_folds(false)
api.nvim_win_set_cursor(go_win, { anchor + 2, 0 })
key("zc")
assert(group_text(fold_rows(anchor + 2)[1], "ReviewFold"))
local method, level, enabled = vim.wo.foldmethod, vim.wo.foldlevel, vim.wo.foldenable
vim.wo.foldmethod = "manual"
vim.cmd("2,5fold")
api.nvim_win_set_cursor(go_win, { 2, 0 })
assert(vim.fn.foldclosed(2) == 2)
key("za")
assert(vim.fn.foldclosed(2) == -1, "Review mode swallowed a native za")
key("zc")
assert(vim.fn.foldclosed(2) == 2)
key("zR")
assert(vim.fn.foldclosed(2) == -1)
assert_folds(false)
key("zM")
assert(vim.fn.foldclosed(2) == 2)
assert_folds(true)
key("zR")
vim.cmd("normal! zE")
vim.wo.foldmethod = "expr"
vim.cmd("normal! zx")
key("zR")
assert(vim.fn.foldlevel(anchor - 1) > 0, "Tree-sitter did not find the Go function fold")
api.nvim_win_set_cursor(go_win, { anchor - 1, 0 })
key("za")
assert(vim.fn.foldclosed(anchor) == anchor - 1, "za failed on the Go function")
key("zR")
assert(vim.fn.foldclosed(anchor) == -1)
api.nvim_win_set_cursor(go_win, { anchor, 0 })
key("jzM")
assert(vim.fn.line("$") == 1)
key("q")
assert(vim.fn.foldclosed(anchor) == -1, "Reader command closed a real code fold")
key("zR")
vim.wo.foldmethod = method
if method == "manual" then
  -- Switching back to manual keeps the folds from the temporary Tree-sitter expression.
  vim.cmd("normal! zE")
end
vim.wo.foldlevel, vim.wo.foldenable = level, enabled
assert(vim.fn.foldclosed(anchor) == -1, "The fold test left the sample inside a code fold")
assert(vim.bo.buftype == "" and api.nvim_buf_get_changedtick(go) == go_tick)
print("PASS: native code folds, discussion folds, colors, dividers, reader height and cursor")
assert(map("<Down>").desc == "Step Into" and map("<Up>").desc == "Step Out")
api.nvim_win_set_cursor(go_win, { anchor + 1, 4 })
local origin = api.nvim_win_get_cursor(go_win)
for _, exit in ipairs({ "<Esc>", "q", "j" }) do
  key("k")
  assert(vim.fn.getline("."):find("preserve any unsaved"), vim.fn.getline("."))
  assert(api.nvim_win_get_cursor(go_win)[1] == anchor, "The gutter should point to the source above @leo")
  key(exit)
  assert(api.nvim_get_current_win() == go_win and vim.deep_equal(api.nvim_win_get_cursor(go_win), origin))
end
key("kzazaq")
assert(api.nvim_get_current_win() == go_win and vim.deep_equal(api.nvim_win_get_cursor(go_win), origin))
key("kggk")
assert(api.nvim_get_current_win() == go_win and vim.fn.line(".") == anchor)
key("j")
assert(vim.fn.getline("."):find("^%s*@mira 1 day ago"))
key("k")
assert(api.nvim_get_current_win() == go_win and vim.fn.line(".") == anchor)
key("j")
local reader = api.nvim_get_current_buf()
api.nvim_set_current_win(go_win)
wait_for(function()
  return not api.nvim_buf_is_valid(reader)
end, "A discussion stayed open after leaving its window")
key(" ga")
assert(vim.fn.getline(".") == "")
key("ACheck this boundary<CR>One second earlier<Esc>")
assert(vim.fn.getline(2) == "One second earlier")
vim.cmd.write()
wait_for(function()
  return api.nvim_get_current_buf() == go and overlay(go):find("Check this boundary")
end, "Missing Go draft")
assert_dividers(2)
do
  local _, borders = fold_rows(anchor)
  assert(bubbles(go)[anchor] == "ReviewPending")
  assert(
    borders[1] == "ReviewOpen" and borders[#borders] == "ReviewPending",
    "Sibling threads lost their colors"
  )
end
key("j")
local discussion = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
assert(discussion:find("@mira") and discussion:find("Check this boundary"))
key("G")
assert(vim.trim(vim.fn.getline(".")) == "One second earlier", "Extra marker on a continuation line")
assert(vim.fn.getline("$"):find("%S") == vim.fn.getline(vim.fn.line("$") - 1):find("%S"))
key("zc")
assert(vim.fn.getline("."):find("@you") and vim.fn.getline("."):find("▸"), "Closed the wrong thread")
assert(
  vim.fn.getline("."):find("Check this boundary One second earlier", 1, true),
  "Fold lost multiline text"
)
assert(overlay(go):find("session%-expired"), "Closing the draft also closed the other thread")
key("zC")
assert(not overlay(go):find("session%-expired"))
key("zA")
assert(overlay(go):find("session%-expired"))
key("zA")
assert(not overlay(go):find("session%-expired"))
key("zO")
assert(overlay(go):find("session%-expired") and vim.fn.getline("."):find("@you"))
assert_dividers(2)
key("q")
assert(api.nvim_get_current_win() == go_win)
key("4j")
key("j")
assert(vim.fn.getline("."):find("pending"))
key(" gr")
assert(api.nvim_get_current_win() == go_win)
assert(tree.winid() == sidebar and not overlay(go):find("mira"))
assert(tree_text():find("policy.go", 1, true) and not vim.wo[sidebar].winbar:find("U filter"))
key(" e")
assert(not tree.is_visible() and api.nvim_get_current_win() == go_win)
local old_visual = vim.fn.maparg(" ga", "x", false, true)
key(" gr")
assert(overlay(go):find("Check this boundary") and overlay(go):find("mira"))
assert(vim.fn.maparg(" ga", "x") ~= "", "Missing Visual Space g a in review mode")
local function highlighted(first, last)
  local ns = api.nvim_get_namespaces()["review.threads"]
  for _, mark in ipairs(api.nvim_buf_get_extmarks(go, ns, 0, -1, { details = true })) do
    if mark[4].hl_group == "ReviewRange" and mark[2] == first - 1 and mark[4].end_row == last then
      return true
    end
  end
  return false
end
local function save_draft()
  vim.cmd.write()
  wait_for(function()
    return api.nvim_get_current_win() == go_win
  end, "Saving the comment did not restore the Go window")
end
do
  local line = api.nvim_buf_line_count(go) - 1
  local function space()
    return api.nvim_win_text_height(go_win, { start_row = line, end_row = line, end_vcol = 0 }).fill
  end
  local original = space()
  api.nvim_win_set_cursor(go_win, { line - 3, 0 })
  key("V3j ga")
  assert(highlighted(line - 3, line))
  local draft_mark = api.nvim_buf_get_extmarks(go, -1, { line - 1, 0 }, { line - 1, -1 }, {
    type = "virt_lines",
    details = true,
  })[1]
  assert(color(draft_mark[4].virt_lines[1][1][2]) == yellow, "New draft border should be yellow")
  assert(space() == original + 1, "The draft covers the next line of code")
  key("AFirst line<CR>Second line<Esc>")
  api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
  assert(space() == original + 2, "A multiline draft overlaps the source")
  key("q")
  assert(api.nvim_get_current_win() == go_win and not highlighted(line - 3, line))
  assert(space() == original and not overlay(go):find("First line"), "Canceled draft left a gap")
  key(" ga")
  key("Aquick question<Esc>")
  key(":q<CR>")
  assert(api.nvim_get_current_win() == go_win and space() == original)
  assert(not overlay(go):find("quick question") and api.nvim_buf_get_changedtick(go) == go_tick)
  print("PASS: new drafts make room above the next line and cancel with q or :q")
end
do
  local line = anchor + 4
  local sample = "Should we return the remaining time, too?"
  local function check_pair(first, second)
    local marks = api.nvim_buf_get_extmarks(
      go,
      ns,
      { line - 1, 0 },
      { line - 1, -1 },
      { type = "virt_lines" }
    )
    assert(#marks == 1, "Separate virtual line blocks can display in reverse order")
    local rows = fold_rows(line)
    assert(#rows == 5 and group_text(rows[3], "ReviewDivider"), "Expected one divider between two drafts")
    for _, row in ipairs(rows) do
      assert(row[1][1] == rows[1][1][1], "Uneven comment indentation")
    end
    for _, i in ipairs({ 1, 4 }) do
      assert(
        group_text(rows[i], "ReviewAuthor") == "@you" and group_text(rows[i], "ReviewPending"):find("pending")
      )
    end
    assert(group_text(rows[2], "ReviewComment") == first, "Saving changed the order of the drafts")
    assert(
      vim.iter(rows[5]):any(function(chunk)
        return chunk[1] == second and chunk[2] == "ReviewComment"
      end),
      "Missing the second draft"
    )
  end
  api.nvim_win_set_cursor(go_win, { line, 0 })
  key(" ga")
  assert(vim.fn.getline(1) == "")
  key("Athis is foo<Esc>")
  save_draft()
  check_pair("this is foo", sample)
  choose("j", "edit")
  local root_col = api.nvim_win_get_config(0).col
  key("A unsaved change<Esc>")
  key(":q<CR>")
  assert(api.nvim_get_current_win() == go_win)
  check_pair("this is foo", sample)
  choose("jj", "cancel")
  assert(vim.fn.getline("."):find("this is foo"), "Cancel moved off the original comment")
  choose("", "reply")
  local reply_col = root_col + vim.fn.strdisplaywidth("↳ ")
  assert(api.nvim_win_get_config(0).col == reply_col, "New reply starts under the arrow")
  assert(vim.fn.getline(1) == "" and overlay(go):find("this is foo") and overlay(go):find("Should we"))
  key("A// @ Following up<CR>@Part two<Esc>")
  assert(vim.fn.getline(2) == "@Part two", "Enter inserted a comment leader")
  save_draft()
  local rows = fold_rows(line)
  assert(group_text(rows[3], "ReviewDivider") == "↳ " and group_text(rows[3], "ReviewAuthor") == "@you")
  assert(group_text(rows[3], "ReviewPending") == "  ◇ pending" and rows[3][#rows[3]][1]:find("^ ─"))
  for i = 4, 5 do
    assert(vim.fn.strdisplaywidth(rows[i][1][1]) == reply_col, "Misaligned multiline reply")
  end
  assert(not group_text(rows[6], "ReviewDivider"):find("↳"), "A separate thread looks like a reply")
  key("jzc")
  assert(
    vim.fn.getline("."):find("1 reply") and not overlay(go):find("Part two") and overlay(go):find("Should we")
  )
  key("zoq")
  key(" gr")
  key(" gr")
  choose("j4j", "edit")
  assert(api.nvim_win_get_config(0).col == reply_col, "Editing a reply moved its text")
  assert(
    vim.fn.getline(1) == "// @ Following up" and vim.fn.getline(2) == "@Part two",
    "Lost literal comment text"
  )
  key("GA revised<Esc>")
  save_draft()
  assert(overlay(go):find("Part two revised"))
  delete_pending("j4j", true)
  assert(overlay(go):find("Part two revised"), "Cancel deleted a reply")
  delete_pending("j4j")
  check_pair("this is foo", sample)
  api.nvim_win_set_cursor(go_win, { line + 1, 0 })
  key("kza")
  assert(vim.fn.getline("."):find("▸") and not vim.fn.getline(1):find("▸"))
  choose("", "edit")
  assert(vim.fn.getline(1) == sample, "Opening the second draft picked its sibling")
  local config = api.nvim_win_get_config(0)
  assert(config.row == 4 and config.height == 1, "The editor covered the first comment or its divider")
  key("A Yes.<Esc>")
  save_draft()
  key("zR")
  check_pair("this is foo", sample .. " Yes.")
  choose("j", "edit")
  assert(vim.fn.getline(1) == "this is foo")
  assert(api.nvim_win_get_config(0).row == 2 and api.nvim_win_get_height(0) == 1, "Editor covered the header")
  key("A edited<Esc>")
  save_draft()
  key(" gr")
  key(" gr")
  check_pair("this is foo edited", sample .. " Yes.")
  delete_pending("jG")
  key(" gr")
  key(" gr")
  assert(#fold_rows(line) == 2 and overlay(go):find("this is foo edited"), "Deleted draft came back")
  delete_pending("j")
  assert(#fold_rows(line) == 0 and not bubbles(go)[line])
  print("PASS: ordered same-line drafts, targeted fold, edits and deletion across review toggles")
end
do
  api.nvim_win_set_cursor(go_win, { anchor, 0 })
  key(" ga")
  assert(vim.fn.getline(1) == "", "Starting a second thread reopened the first draft")
  key("ASecond reply<CR>Last line<Esc>")
  save_draft()
  assert_dividers(3)
  choose("jG", "edit")
  assert(vim.fn.getline(1) == "Second reply" and vim.fn.getline(2) == "Last line")
  key("GA edited<Esc>")
  save_draft()
  key(" gr")
  key(" gr")
  key("jG")
  assert(vim.trim(vim.fn.getline(".")) == "Last line edited", "Editing a continuation lost the draft")
  choose("4k", "edit")
  assert(vim.fn.getline(1) == "Check this boundary")
  key("A!<Esc>")
  save_draft()
  key(" gr")
  key(" gr")
  choose("jG", "edit")
  assert(vim.fn.getline(1) == "Second reply", "Editing the first draft reordered the pair")
  key('gg"_dG')
  save_draft()
  assert_dividers(2)
  choose("jG", "edit")
  assert(vim.fn.getline(1) == "Check this boundary!")
  key('gg$"_x')
  save_draft()
  assert(not overlay(go):find("Second reply") and overlay(go):find("One second earlier"))
  print("PASS: two multiline discussions on the same line keep their identity and order")
end
local function mark_reference()
  require("illuminate.highlight").range(go, { anchor - 1, 1 }, { anchor - 1, 4 }, 1)
  local ns = api.nvim_get_namespaces()["illuminate.highlight"]
  assert(#api.nvim_buf_get_extmarks(go, ns, 0, -1, {}) > 0)
  return function()
    assert(#api.nvim_buf_get_extmarks(go, ns, 0, -1, {}) == 0, "Code references stayed in a discussion")
  end
end
api.nvim_win_set_cursor(go_win, { anchor - 2, 0 })
local assert_clear = mark_reference()
key("V2j ga")
assert_clear()
assert(vim.bo.buftype == "acwrite" and vim.fn.getline(".") == "", "Overwrote a single-line draft")
assert(highlighted(anchor - 2, anchor))
key("ACheck these three lines<Esc>")
save_draft()
assert(vim.fn.line(".") == anchor and not highlighted(anchor - 2, anchor), "Saved range stayed highlighted")
assert(bubbles(go)[anchor] == signs[7] and bubbles(go)[anchor - 2] == signs[7])
key("j")
assert(table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("Check these three lines"))
assert(not highlighted(anchor - 2, anchor), "A sibling discussion highlighted the range")
key("G")
api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
assert(highlighted(anchor - 2, anchor), "Reading the range did not highlight it")
key("za")
local range_label = ("L%d–L%d"):format(anchor - 2, anchor)
assert(highlighted(anchor - 2, anchor) and vim.fn.getline("."):find(range_label, 1, true))
key("zagg")
api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
assert(not highlighted(anchor - 2, anchor), "Moving to another thread left the range highlighted")
key("q")
api.nvim_win_set_cursor(go_win, { anchor + 1, 0 })
assert_clear = mark_reference()
key("k")
assert_clear()
assert(highlighted(anchor - 2, anchor), "Entering from below missed the range")
key("k")
choose("", "edit")
assert(vim.fn.getline(1) == "Check these three lines", "Reader opened the single-line draft")
assert(highlighted(anchor - 2, anchor))
key("q")
assert(not highlighted(anchor - 2, anchor), "Canceling an edit left the range highlighted")
choose("jG3k", "edit")
assert(vim.fn.getline(1) == "Check this boundary")
key("A please<Esc>")
save_draft()
key(" gr")
assert(
  not highlighted(anchor - 2, anchor) and vim.deep_equal(vim.fn.maparg(" ga", "x", false, true), old_visual)
)
key(" gr")
assert(not highlighted(anchor - 2, anchor) and overlay(go):find("Check this boundary please"))
key("v2k ga")
assert(vim.fn.getline(1) == "" and highlighted(anchor - 2, anchor))
vim.cmd("q!")
choose("jG", "edit")
assert(vim.fn.getline(1) == "Check these three lines", "Reader lost the range")
key("A together<Esc>")
save_draft()
do
  local items = discussions("three lines together")
  local ranges = vim.tbl_filter(function(item)
    return item.text:find("three lines together", 1, true) ~= nil
  end, items)
  assert(#ranges == 1 and ranges[1].pos[1] == anchor - 2 and ranges[1].end_pos[1] == anchor)
  local panel = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(panel:find("session.go", 1, true) and panel:find("session_test.go", 1, true), panel)
  assert(panel:find("resolved") and panel:find("pending") and panel:find("Idle timeout"), panel)
  leave_panel("K")
  assert(vim.fn.search("three lines together", "cw") > 0 and vim.fn.search("Check this boundary", "cw") == 0)
  key("q")
  leave_panel("o")
  assert(api.nvim_get_current_win() == go_win and vim.fn.line(".") == anchor - 2)
end
api.nvim_win_set_cursor(go_win, { anchor, 0 })
key("<C-v>2k ga")
assert(vim.fn.getline(1) == "")
vim.cmd("q!")
delete_pending("jG")
assert(not highlighted(anchor - 2, anchor) and not overlay(go):find("three lines"))
assert(overlay(go):find("Check this boundary please"))
key("V2j ga")
assert(highlighted(anchor, anchor + 2))
vim.cmd("q!")
assert(not highlighted(anchor, anchor + 2))
api.nvim_win_set_cursor(go_win, { anchor + 1, 0 })
key("V2j ga")
key("ASeparate range comment<Esc>")
save_draft()
assert(not highlighted(anchor + 1, anchor + 3))
assert(bubbles(go)[anchor + 1] == signs[7] and not bubbles(go)[anchor + 3])
key("j")
assert(highlighted(anchor + 1, anchor + 3))
key("q")
assert(not highlighted(anchor + 1, anchor + 3), "Leaving a discussion kept the range visible")
choose("j", "edit")
key('"_dd')
save_draft()
assert(not bubbles(go)[anchor + 1], "Deleted range left a sign behind")
print("PASS: review signs, folds, pending replies, diagnostics, ranges and cleanup")
print(
  "PASS: linewise, reversed and blockwise drafts, same-line notes, persistence, Trouble ranges and cleanup"
)
assert(api.nvim_buf_get_changedtick(go) == go_tick and not vim.bo.modified)
local go_hover = map("K")
key(" gr")
no_diff(go)
assert(vim.deep_equal(map("K"), go_hover) and not next(map(" ga")))
assert(not bubbles(go)[anchor + 2] and bubbles(go)[anchor] == "ReviewPending")
assert(not overlay(go):find("@mira") and not tree.is_visible())
api.nvim_win_set_cursor(go_win, { anchor, 0 })
key(" gp")
assert(api.nvim_win_get_config(0).relative ~= "")
assert(not vim.wo.winhighlight:find("NormalFloat:"), "Thread preview overrides the popup background")
local peek = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
assert(
  peek:find("@mira") and peek:find("@leo") and peek:find("Check this boundary") and not peek:find("@sam")
)
assert(peek:find("session%-expired.png") and not peek:find("K  preview"), "Unexpected image shortcut in peek")
key("<Esc>")
assert(api.nvim_get_current_win() == go_win and vim.deep_equal(map("K"), go_hover))
key(" gpL")
assert(api.nvim_get_current_win() == go_win and api.nvim_get_current_buf() ~= go)
key("H")
assert(api.nvim_get_current_buf() == go and vim.deep_equal(map("K"), go_hover))
print("PASS: automatic PR signs, pending ranges, floating preview, K and resolved filtering")
vim.cmd.tabclose()
source()
assert(text() == pending)
print("PASS: Go demo, gopls, Go Tree-sitter, full tree, optional filter, gd, Ctrl-o, draft and original tab")

-- Start directly from a Go source file with no active review.
do
  vim.cmd.tabnew()
  vim.cmd.tcd(vim.fn.fnameescape(demo))
  vim.cmd.edit("session.go")
  local original_tab = api.nvim_get_current_tabpage()
  local original_buf = api.nvim_get_current_buf()
  local tick = api.nvim_buf_get_changedtick(original_buf)
  local count = #api.nvim_list_tabpages()
  key(" go")
  local overview = api.nvim_get_current_buf()
  local function at(text)
    assert(vim.fn.search("\\V" .. text, "cw") > 0, "Missing " .. text)
  end
  local function contains(text)
    return vim.fn.search("\\V" .. text, "cnw") > 0
  end
  local function save(text)
    assert(vim.bo.buftype == "acwrite")
    api.nvim_buf_set_lines(0, 0, -1, false, { text })
    vim.cmd.write()
    wait_for(function()
      return api.nvim_get_current_buf() == overview and contains(text)
    end, "Saving " .. text)
  end
  assert(vim.bo.filetype == "review-overview" and vim.bo.readonly and not vim.bo.modifiable)
  assert(#api.nvim_list_tabpages() == count + 1 and not tree.is_visible())
  assert(vim.fn.getline(1):find("expired.go") and contains("session_test.go"))
  for lhs, word in pairs({
    za = "Toggle",
    zo = "Open",
    zc = "Close",
    zM = "Collapse all",
    zR = "Expand all",
    ["]c"] = "Next change",
    ["[c"] = "Previous change",
    ["]f"] = "Next file",
    ["[f"] = "Previous file",
    [" gx"] = "Open image externally",
  }) do
    local desc = vim.fn.maparg(lhs, "n", false, true).desc
    assert(desc and vim.startswith(desc, word), lhs .. " has the wrong label: " .. tostring(desc))
  end
  header_color("expired.go", "ReviewDiffDeleteNr")
  key("]f")
  assert(vim.fn.getline("."):find("session.go"))
  header_color("session.go", "Normal")
  header_color("+4", "ReviewTreeAdded")
  header_color("-2", "ReviewDiffDeleteNr")
  key("]f")
  header_color("session_test.go", "ReviewTreeAdded")
  key("[f")
  key("za")
  header_color("session.go", "Normal")
  assert(not contains("remaining :=") and contains("session_test.go"))
  key("zaj")
  assert(vim.fn.getline("."):find("4 unchanged lines"))
  key("za")
  assert(contains("// Package session tracks"))
  key("za")
  assert(not contains("// Package session tracks"))
  key("]c")
  assert(vim.fn.getline("."):find("idleTimeout - now", 1, true))
  key("]c")
  assert(vim.fn.getline("."):find("case remaining < 0:"))
  key("[c")
  local old = vim.fn.line(".")
  key("Vj ga")
  assert(api.nvim_get_current_buf() == overview, "A mixed LEFT and RIGHT selection opened a draft")
  key("k ga")
  save("Overview old line")
  local discussion = require("review").current().threads
  assert(vim.iter(discussion):any(function(t)
    return t.side == "LEFT"
      and t.line == 8
      and t.path == "session.go"
      and t.comments[1].body == "Overview old line"
  end))
  at("Overview old line")
  choose("", "edit")
  assert(vim.fn.getline(1) == "Overview old line")
  save("Edited in overview")
  at("Edited in overview")
  delete_pending("")
  wait_for(function()
    return not contains("Edited in overview")
  end, "Deleting from overview")
  api.nvim_win_set_cursor(0, { old, 0 })
  key("<CR>")
  assert(
    api.nvim_get_current_tabpage() == original_tab
      and vim.bo.readonly
      and vim.fn.getline("."):find("idleTimeout - now", 1, true)
  )
  key(" go")
  assert(api.nvim_get_current_buf() == overview and vim.fn.line(".") == old)
  at("Can we warn users")
  key("za")
  assert(not contains("preserve any unsaved input"))
  key("za")
  assert(contains("preserve any unsaved input"))
  at("Can we warn users")
  key(" ga")
  save("Inline reply from overview")
  at("Inline reply from overview")
  delete_pending("")
  wait_for(function()
    return not contains("Inline reply from overview")
  end, "Deleting a reply")
  wait_for(function()
    return contains("│ Active ├") and contains("session-expired.png")
  end, "Missing overview Mermaid or image")
  at("func TestCheck")
  local row = vim.fn.line(".")
  key("zt")
  local top = vim.fn.line("w0")
  key("<CR>")
  assert(api.nvim_get_current_tabpage() == original_tab and vim.bo.filetype == "go" and vim.fn.line(".") == 8)
  assert(api.nvim_buf_get_name(0) == demo .. "/session_test.go" and api.nvim_buf_is_loaded(original_buf))
  key(" e")
  wait_for(function()
    return tree_status("expired.go") == "" and tree_status("session_test.go") == ""
  end, "Review tree missing after Enter")
  key(" e")
  key(" go")
  assert(
    api.nvim_get_current_buf() == overview and vim.fn.line(".") == row and vim.fn.line("w0") == top,
    "Lost overview position"
  )
  key("gg]c")
  assert(vim.fn.getline(".") == "package session")
  key("<CR>")
  assert(vim.bo.readonly and api.nvim_buf_get_name(0):find("expired.go"))
  key("q go")
  key("zM")
  assert(api.nvim_buf_line_count(0) == 3)
  key("zR")
  assert(contains("func TestCheck"))
  key(" gr")
  assert(not require("review").current() and not api.nvim_buf_is_valid(overview))
  assert(#api.nvim_list_tabpages() == count and api.nvim_get_current_tabpage() == original_tab)
  assert(api.nvim_buf_get_changedtick(original_buf) == tick)
  vim.cmd.tabclose()
  source()
  print(
    "PASS: direct overview, files, context, changes, folds, comments, deletion, Markdown, full files, tree and cleanup"
  )
end

-- Thread navigation must not steal screen-line motions inside a wrapped source line.
local long = "-- " .. ("abcd "):rep(75)
api.nvim_buf_set_lines(buf, -1, -1, false, { long, long })
local row = api.nvim_buf_line_count(buf) - 1
api.nvim_win_set_cursor(win, { row, 0 })
vim.wo.wrap = true
vim.cmd("ReviewDemo!")
key("j")
source()
assert(vim.fn.line(".") == row and vim.fn.col(".") > 1, "j skipped the wrapped text")
key("$")
key("j")
assert(vim.fn.getline("."):find("@mira 1 day ago"), "j skipped a discussion after wrapped text")
key("Gj")
source()
assert(vim.fn.line(".") == row + 1)
key("$")
key("k")
source()
assert(vim.fn.line(".") == row + 1, "k skipped the wrapped text")
key("0k")
assert(vim.fn.getline("."):find("preserve any unsaved"), "k skipped the discussion above wrapped text")
assert(api.nvim_win_get_cursor(win)[1] == row)
key("<Esc>")
source()
assert(vim.fn.line(".") == row + 1 and vim.fn.col(".") == 1)
local wrapped = api.nvim_win_text_height(win, { start_row = row, end_row = row, start_vcol = 0 }).all
assert(wrapped > 1 and vim.bo.modified)
key(" ga")
assert(api.nvim_win_get_config(0).row == wrapped, "Draft covers a wrapped source line")
key("AUnsaved comment<Esc>q")
assert(api.nvim_get_current_buf() == buf and vim.bo.modified and vim.fn.getline(".") == long)
key("V1k ga")
assert(vim.bo.buftype == "acwrite")
key("AThis includes the last line<Esc>")
vim.cmd.write()
wait_for(function()
  return api.nvim_get_current_buf() == buf
end, "Closing a comment at EOF")
api.nvim_buf_set_lines(buf, row - 1, row - 1, false, { "-- inserted before selection" })
api.nvim_exec_autocmds("TextChanged", { buffer = buf })
assert(overlay():find(("L%d–L%d"):format(row + 1, row + 2), 1, true), "Stale range after source edit")
assert(bubbles(buf)[row + 1] == signs[7] and not bubbles(buf)[row + 2], "The sign did not follow the block")
api.nvim_win_set_cursor(win, { row + 2, 0 })
choose("$j", "edit")
assert(vim.fn.getline(".") == "This includes the last line")
vim.cmd("q!")
key(" gr")
assert(vim.deep_equal(disk, vim.fn.readfile(path)))
print("PASS: movement through threads, Visual yank, counts, wrapped source lines, mapping cleanup")
