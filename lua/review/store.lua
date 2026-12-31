local M = {}

-- Keep local notes ahead of the demo's pending example, including after reload.
local function add(session, thread)
  local threads = session.threads
  local last = threads[#threads]
  table.insert(threads, last and last.example and #threads or #threads + 1, thread)
end

-- Merge pending edits by GitHub comment ID. Always use the current review for
-- other people's comments, even when the thread has moved or acquired replies.
local function merge(thread, drafts)
  local comments, edits = {}, {}
  for _, draft in ipairs(drafts) do
    if draft.id then
      edits[draft.id] = draft
    end
  end
  for _, original in ipairs(thread.originals or {}) do
    table.insert(comments, original.mine and edits[original.id] or original)
  end
  for _, draft in ipairs(drafts) do
    if not draft.id then
      table.insert(comments, draft)
    end
  end
  thread.drafts, thread.comments = drafts, comments
end

-- An edit can lose its target even when the rest of the discussion survives.
-- Keep the original IDs on disk so a later refresh can reattach the draft.
local function restore_replies(s)
  local parents, pending = {}, {}
  for _, t in ipairs(s.threads) do
    if t.key and not t.unavailable then
      parents[t.key] = t
      for _, c in ipairs(t.comments) do
        if c.mine and c.pending and c.id then
          pending[c.id] = { thread = t, review = c.review_id }
        end
      end
    end
  end
  for key, drafts in pairs(s.changes) do
    local parent = parents[key]
    local attached = {}
    for _, draft in ipairs(drafts) do
      local original = pending[draft.id]
      if
        parent
        and (not draft.id or original and original.thread == parent and original.review == draft.review_id)
      then
        table.insert(attached, draft)
      else
        local origin = draft.origin or parent or {}
        draft.mine, draft.unsynced = true, true
        table.insert(s.threads, {
          detached = key,
          unavailable = true,
          state = "detached",
          path = origin.path or "[Detached drafts]",
          side = origin.side,
          line = origin.line or 1,
          start_line = origin.start_line,
          unknown_line = not origin.line,
          drafts = { draft },
          comments = { draft },
        })
      end
    end
    s.changes[key] = #attached > 0 and attached or nil
  end
end

function M.has_detached(session)
  for _, t in ipairs(session.threads) do
    if t.detached then
      return true
    end
  end
  return false
end

function M.open(session)
  local scope = session.demo and "demo" or session.pr and session.pr.id or "branch:" .. session.branch
  local key = vim.fn.sha256(session.root .. "\n" .. scope)
  local dir = vim.fn.stdpath("state") .. "/review.nvim/projects"
  session.path = dir .. "/" .. key .. ".json"
  session.changes = {}
  if vim.fn.filereadable(session.path) == 1 then
    session.snapshot = vim.fn.readfile(session.path)
    local notes = vim.json.decode(table.concat(session.snapshot, "\n"))
    for _, note in ipairs(notes) do
      local parent = note.thread_key or note.sample_key
      if parent then
        session.changes[parent] = note.comments
      else
        if note.side == "LEFT" and note.base and note.base ~= session.base then
          note.unavailable = true
        end
        add(session, note)
      end
    end
  end
  local count = #session.threads
  if session.pr and session.threads_loaded then
    restore_replies(session)
  end
  for i = count, 1, -1 do
    local thread = session.threads[i]
    local drafts = session.changes[thread.key]
    if thread.personal or thread.example then
      drafts = drafts or thread.comments
    else
      thread.originals = thread.comments
      drafts = drafts or {}
    end
    for _, draft in ipairs(drafts) do
      draft.mine = true
      if session.pr then
        draft.unsynced = true
      end
    end
    merge(thread, drafts)
    if thread.example and #thread.comments == 0 then
      table.remove(session.threads, i)
    end
  end
end

local function snapshot(session, target, drafts, position)
  local notes = {}
  local function append(t, comments)
    if #comments > 0 then
      local line = position(t)
      table.insert(notes, {
        path = t.path,
        side = t.side,
        base = t.base,
        line = line,
        start_line = t.start_line,
        reviewed = t.reviewed,
        reviewed_start = t.reviewed_start,
        state = t.state,
        personal = true,
        comments = comments,
      })
    end
  end
  for _, t in ipairs(session.threads) do
    if t.personal then
      append(t, t == target and drafts or t.drafts)
    end
  end
  if not target.comments then
    append(target, drafts)
  end
  local changes = vim.tbl_extend("force", {}, session.changes)
  if target.key then
    -- An empty list suppresses a deleted example on the next demo launch.
    if #drafts > 0 or target.example then
      changes[target.key] = drafts
    else
      changes[target.key] = nil
    end
  end
  local saved = {}
  for key, comments in pairs(changes) do
    saved[key] = vim.list_extend({}, comments)
  end
  for _, t in ipairs(session.threads) do
    if t.detached and t ~= target then
      saved[t.detached] = vim.list_extend(saved[t.detached] or {}, t.drafts)
    end
  end
  for key, comments in pairs(saved) do
    table.insert(notes, { thread_key = key, comments = comments })
  end
  return { vim.json.encode(notes) }, changes
end

function M.save(session, thread, existing, comment, position)
  local path = session.path
  local disk = vim.fn.filereadable(path) == 1 and vim.fn.readfile(path) or nil
  assert(
    vim.deep_equal(disk, session.snapshot),
    "Local review changed in another session. Copy your draft before reopening."
  )
  if session.pr and thread.key and comment then
    comment.origin = {
      path = thread.path,
      side = thread.side,
      line = thread.reviewed or thread.line,
      start_line = thread.reviewed_start,
    }
  end
  local drafts, replaced = {}, false
  for _, draft in ipairs(thread.drafts or {}) do
    if draft == existing then
      replaced = true
      if comment then
        table.insert(drafts, comment)
      end
    else
      table.insert(drafts, draft)
    end
  end
  if comment and not replaced then
    table.insert(drafts, comment)
  end
  local data, changes = snapshot(session, thread, drafts, position)
  vim.fn.mkdir(vim.fs.dirname(path), "p", 448)
  local tmp = path .. "." .. vim.fn.getpid() .. ".tmp"
  assert(vim.fn.writefile(data, tmp, "s") == 0, "Cannot write " .. tmp)
  assert(vim.uv.fs_rename(tmp, path))
  session.snapshot, session.changes = data, changes
  local new = not thread.comments
  merge(thread, drafts)
  if new then
    add(session, thread)
  elseif #thread.comments == 0 then
    table.remove(session.threads, vim.fn.index(session.threads, thread) + 1)
  end
end

-- Move only the acknowledged draft out of the local store. Replies on the same
-- line can belong to a different thread, even when their text is identical.
function M.accept(s, thread, draft, remote, key, position)
  if thread.personal then
    thread.key, thread.personal, thread.state = key, nil, "unresolved"
    thread.reviewed, thread.reviewed_start = draft.anchor.line, draft.anchor.startLine
    thread.originals = {}
  end
  local replaced = false
  for i, original in ipairs(thread.originals) do
    if original.id == remote.id then
      thread.originals[i], replaced = remote, true
    end
  end
  if not replaced then
    table.insert(thread.originals, remote)
  end
  M.save(s, thread, draft, nil, position)
end

function M.remove_remote(s, thread, comment)
  table.remove(thread.originals, vim.fn.index(thread.originals, comment) + 1)
  merge(thread, thread.drafts)
  if #thread.comments == 0 then
    table.remove(s.threads, vim.fn.index(s.threads, thread) + 1)
  end
end

return M
