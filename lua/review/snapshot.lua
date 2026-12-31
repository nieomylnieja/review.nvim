local api = vim.api
local project = require("review.project")
local diff = require("review.diff")
local syntax = require("review.syntax")
local M = {}
local limit = 2 * 1024 * 1024

-- Read both revisions in batches, without checking out files, starting LSP
-- clients or asking Git to fetch missing blobs from a partial clone.
local function batch(root, option, names)
  local result = vim
    .system(
      { "git", "-C", root, "--no-lazy-fetch", "cat-file", option, "-Z" },
      { stdin = table.concat(names, "\0") .. "\0", timeout = 15000 }
    )
    :wait()
  if result.code ~= 0 then
    error(vim.trim(result.stderr))
  end
  return result.stdout
end

local function blobs(root, names)
  local contents, errors = {}, {}
  if #names == 0 then
    return contents, errors
  end
  local info = vim.split(batch(root, "--batch-check", names), "\0", { plain = true })
  local ids, keys = {}, {}
  for i, name in ipairs(names) do
    local id, size = info[i]:match("^(%x+) blob (%d+)$")
    if not id then
      errors[name] = "Revision unavailable locally"
    elseif tonumber(size) > limit then
      errors[name] = "File exceeds 2 MiB"
    else
      table.insert(ids, id)
      table.insert(keys, name)
    end
  end
  if #ids > 0 then
    local data = batch(root, "--batch", ids)
    local offset = 1
    for i, name in ipairs(keys) do
      local first, last, id, size = data:find("(%x+) blob (%d+)%z", offset)
      assert(first == offset and id == ids[i], "Incomplete Git response for " .. name)
      contents[name] = data:sub(last + 1, last + tonumber(size))
      offset = last + tonumber(size) + 2
    end
  end
  return contents, errors
end

local function working_copy(name, buf)
  if buf then
    local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    return text .. (vim.bo[buf].endofline and text ~= "" and "\n" or "")
  end
  local stat = vim.uv.fs_lstat(name)
  if not stat then
    return nil, "Working file unavailable"
  end
  if stat.type == "link" then
    return vim.uv.fs_readlink(name)
  end
  if stat.type ~= "file" then
    return nil, "No text preview"
  end
  if stat.size > limit then
    return nil, "File exceeds 2 MiB"
  end
  local ok, lines = pcall(vim.fn.readfile, name, "b")
  if not ok then
    return nil, "Cannot read working file"
  end
  for _, line in ipairs(lines) do
    if line:find("\n", 1, true) then
      return nil, "Binary file"
    end
  end
  return table.concat(lines, "\n")
end

local function revision(text, lang)
  text = text:gsub("\r\n", "\n")
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  return { before = text, lines = lines, syntax = {}, lang = lang, spans = {}, chunks = {} }
end

local function compare(file, before, after)
  local ft = vim.filetype.match({ filename = file.path })
  local lang = ft and vim.treesitter.language.get_lang(ft)
  local old, new = revision(before, lang), revision(after, lang)
  file.old, file.new = old, new
  file.hunks = vim.text.diff(old.before, new.before, { result_type = "indices", algorithm = "histogram" })
  file.added, file.deleted = 0, 0
  for _, hunk in ipairs(file.hunks) do
    local first, removed, start, added = unpack(hunk)
    file.added, file.deleted = file.added + added, file.deleted + removed
    for left, right in pairs(diff.match_lines(old.lines, new.lines, first, removed, start, added)) do
      local red, spans = diff.spans(old.lines[left], new.lines[right])
      old.spans[left] = red
      local green = { [0] = "ReviewDiffAdd" }
      for _, span in ipairs(spans) do
        green[span[1]], green[span[2]] = "ReviewDiffAddText", "ReviewDiffAdd"
      end
      new.spans[right] = green
    end
  end
end

function M.load(s)
  local files, names, buffers = {}, {}, {}
  if not s.pr then
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" then
        buffers[api.nvim_buf_get_name(buf)] = buf
      end
    end
  end
  for _, path in ipairs(vim.fn.sort(vim.tbl_keys(s.files))) do
    local status = s.files[path]
    local f = { path = path, status = status }
    table.insert(files, f)
    if status ~= "A" and s.base and not s.before then
      f.original = project.original_path(s, path)
      f.left = s.base .. ":" .. f.original
      table.insert(names, f.left)
    end
    if status ~= "D" and s.pr then
      f.right = s.pr.headRefOid .. ":" .. path
      table.insert(names, f.right)
    end
  end
  local data, errors = blobs(s.root, names)
  for _, f in ipairs(files) do
    local before = f.status == "A" and "" or s.before and s.before[f.path] or data[f.left]
    local after = f.status == "D" and "" or data[f.right]
    if not s.pr and f.status ~= "D" then
      local path = s.root .. "/" .. f.path
      after, f.problem = working_copy(path, buffers[path])
    end
    if not before or not after then
      f.problem = f.problem or errors[f.left] or errors[f.right] or "Revision unavailable locally"
    elseif before:find("\0", 1, true) or after:find("\0", 1, true) then
      f.problem = "Binary file"
    elseif #after > limit then
      f.problem = "File exceeds 2 MiB"
    else
      compare(f, before, after)
    end
  end
  return files
end

-- Parse in the full revision so a visible range may begin inside a string or comment.
function M.highlight(rev, first, last, base, tabstop)
  if first > last then
    return
  end
  local rows = syntax.rows(rev, rev.lines, first, last - first + 1)
  for i = first, last do
    if not rev.chunks[i] then
      local chunks = syntax.chunks(rev.lines[i], rev.spans[i] or { [0] = base }, rows[i], base)
      diff.expand_tabs(chunks, tabstop)
      rev.chunks[i] = chunks
    end
  end
end

return M
