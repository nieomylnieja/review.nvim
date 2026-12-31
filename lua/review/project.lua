local time = require("review.time")
local M = {}

local file_query = [[
query ReviewFiles($id: ID!, $endCursor: String) {
  viewer { id }
  node(id: $id) {
    ... on PullRequest {
      id headRefOid baseRefOid
      files(first: 100, after: $endCursor) {
        pageInfo { hasNextPage endCursor }
        nodes { path changeType viewerViewedState }
      }
    }
  }
}]]

local thread_query = [[
query($id: ID!, $endCursor: String) {
  viewer { id }
  node(id: $id) {
    ... on PullRequest {
      id headRefOid baseRefOid
      reviewThreads(first: 50, after: $endCursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id path line originalLine diffSide startLine startDiffSide isResolved isOutdated
          comments(first: 100) {
            totalCount
            nodes { id viewerDidAuthor author { login } body state createdAt pullRequestReview { id } }
          }
        }
      }
    }
  }
}]]

local function git_raw(root, ...)
  local result = vim.system({ "git", "-C", root, ... }, { timeout = 10000 }):wait()
  if result.code == 0 then
    return result.stdout
  end
  return nil, vim.trim(result.stderr)
end

local function git(root, ...)
  local out, err = git_raw(root, ...)
  return out and out:gsub("\n$", ""), err
end

function M.github(s, args, callback, stdin)
  local cmd = vim.list_extend({ "gh" }, args)
  s.job = vim.system(
    cmd,
    {
      cwd = s.root,
      stdin = stdin,
      text = true,
      timeout = 30000,
      env = { GH_PROMPT_DISABLED = "1", GH_NO_UPDATE_NOTIFIER = "1" },
    },
    vim.schedule_wrap(function(result)
      if s.stopped then
        return
      end
      s.job = nil
      if result.code ~= 0 then
        local message = vim.trim(result.stderr or "")
        return callback(nil, message ~= "" and message or "gh timed out")
      end
      local ok, data = pcall(vim.json.decode, result.stdout)
      if not ok then
        return callback(nil, "Invalid JSON from gh")
      end
      if type(data) ~= "table" or data.errors then
        return callback(nil, "GitHub returned an incomplete response")
      end
      callback(data)
    end)
  )
end

function M.root()
  local name = vim.api.nvim_buf_get_name(0)
  local dir
  if vim.bo.filetype == "NvimTree" then
    -- A tree can show a linked checkout while its window still has a different :lcd.
    local node = require("nvim-tree.api").tree.get_nodes()
    dir = node and node.absolute_path
  elseif vim.bo.buftype == "" and name ~= "" then
    dir = vim.fn.isdirectory(name) == 1 and name or vim.fs.dirname(name)
  end
  dir = dir or vim.fn.getcwd()
  local root, err = git(dir, "rev-parse", "--show-toplevel")
  if not root then
    return nil, ("Cannot start review in %s. %s"):format(dir, err)
  end
  return root
end

local function branch_base(s, requested)
  local candidates = requested and { requested }
    or {
      git(s.root, "symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD") or "origin/main",
      "main",
      "origin/master",
      "master",
      "HEAD",
    }
  for _, ref in ipairs(candidates) do
    local oid = git(s.root, "rev-parse", "--verify", "-q", "--end-of-options", ref .. "^{commit}")
    if oid then
      local base = git(s.root, "merge-base", "HEAD", oid)
      if base then
        return base, ref
      end
    end
  end
end

function M.local_files(s)
  local base, ref = branch_base(s, s.requested)
  if not base and s.requested then
    return nil, "No common base with " .. s.requested
  end
  local tracked, err = git(
    s.root,
    "diff",
    "--no-ext-diff",
    "--no-textconv",
    "-M",
    "--name-status",
    "-z",
    base or "--cached",
    "--"
  )
  if not tracked then
    return nil, err
  end
  local extra, why = git(s.root, "ls-files", "-z", "--others", "--exclude-standard")
  if not extra then
    return nil, why
  end
  local files, fields = {}, vim.split(tracked, "\0", { plain = true })
  s.renames = {}
  -- With -z, renames and copies have separate source and destination fields.
  local i = 1
  while fields[i] and fields[i] ~= "" do
    local status, path = fields[i]:sub(1, 1), fields[i + 1]
    i = i + 2
    if status == "R" or status == "C" then
      s.renames[fields[i]] = path
      path, i = fields[i], i + 1
    end
    files[path] = status
  end
  for path in extra:gmatch("[^%z]+") do
    files[path] = "A"
  end
  s.label = s.branch .. " vs " .. (ref or "empty tree")
  s.base = base
  return files
end

function M.comment(item)
  local author = item.author
  local review = item.pullRequestReview
  return {
    id = item.id,
    review_id = review and review ~= vim.NIL and review.id or nil,
    mine = item.viewerDidAuthor == true,
    author = author and author ~= vim.NIL and author.login or "deleted",
    body = item.body,
    created_at = time.parse(item.createdAt),
    pending = item.state == "PENDING",
  }
end

-- gh follows one endCursor at a time. Files and discussions can have different page counts.
local function collect(s, pr, query, connection, done)
  local kind = connection == "files" and "file" or "thread"
  M.github(
    s,
    { "api", "graphql", "--paginate", "--slurp", "-f", "query=" .. query, "-f", "id=" .. pr.id },
    function(pages, err)
      if not pages then
        return done(nil, "Could not load review " .. kind .. "s. " .. err)
      end
      local incomplete = "GitHub returned an incomplete " .. kind .. " list"
      if not vim.islist(pages) or #pages == 0 then
        return done(nil, incomplete)
      end
      local items = {}
      for i, page in ipairs(pages) do
        local data = type(page) == "table" and page.data
        local node = type(data) == "table" and data.node
        local part = type(node) == "table" and node[connection]
        if
          type(part) ~= "table"
          or page.errors
          or type(part.nodes) ~= "table"
          or not vim.islist(part.nodes)
          or (i == #pages and part.pageInfo and part.pageInfo.hasNextPage)
        then
          return done(nil, incomplete)
        end
        local viewer = type(data.viewer) == "table" and data.viewer.id
        if
          type(viewer) ~= "string"
          or (s.viewer and viewer ~= s.viewer)
          or node.id ~= pr.id
          or node.headRefOid ~= pr.headRefOid
          or (pr.baseRefOid and node.baseRefOid ~= pr.baseRefOid)
        then
          return done(nil, "The PR or GitHub account changed during loading. Reopen review mode.")
        end
        s.viewer = viewer
        vim.list_extend(items, part.nodes)
      end
      done(items)
    end
  )
end

local function threads(s, pr, done)
  collect(s, pr, thread_query, "reviewThreads", function(items, err)
    if not items then
      return done(err)
    end
    for _, item in ipairs(items) do
      local first = (not item.startDiffSide or item.startDiffSide == item.diffSide)
          and tonumber(item.startLine)
        or nil
      local t = {
        key = item.id,
        path = item.path,
        side = item.diffSide,
        line = tonumber(item.line) or tonumber(item.originalLine) or 1,
        reviewed = tonumber(item.line),
        reviewed_start = first,
        start_line = first,
        unavailable = item.isOutdated or not tonumber(item.line),
        state = item.isOutdated and "outdated" or item.isResolved and "resolved" or "unresolved",
        comments = {},
      }
      for _, comment in ipairs(item.comments.nodes) do
        table.insert(t.comments, M.comment(comment))
      end
      if item.comments.totalCount > #t.comments then
        t.omitted_replies = item.comments.totalCount - #t.comments
        table.insert(t.comments, { author = "review", body = "More replies on GitHub." })
      end
      table.insert(s.threads, t)
    end
    done()
  end)
end

local function lookup(s, fields, found, local_review)
  if vim.fn.executable("gh") == 0 then
    return local_review("gh is unavailable.")
  end
  M.github(s, { "pr", "view", "--json", fields }, function(pr, err)
    if not pr then
      if err:lower():find("no pull requests? found") or err:lower():find("no open pull requests?") then
        return local_review()
      end
      return local_review("PR lookup failed. " .. err)
    end
    if pr.state ~= "OPEN" then
      return local_review()
    end
    s.pr = pr
    found(pr)
  end)
end

-- Background signs need the thread anchors, but no file list or local diff.
function M.load_signs(s, done)
  lookup(s, "id,state,headRefOid", function(pr)
    threads(s, pr, done)
  end, done)
end

function M.branch(root, head)
  local branch = git(root, "branch", "--show-current")
  if branch and branch ~= "" then
    return branch
  end
  head = head or git(root, "rev-parse", "--verify", "HEAD")
  return head and head:sub(1, 10) or "HEAD"
end

function M.load(s, ready, failed)
  s.head = git(s.root, "rev-parse", "--verify", "HEAD")
  s.branch = M.branch(s.root, s.head)
  local function local_review(warning)
    if s.require_pr then
      return failed(
        warning
          or "The PR is no longer open. Reopen review mode with "
            .. require("review.keys").hint("gr")
            .. "."
      )
    end
    local files, err = M.local_files(s)
    if not files then
      return failed(err)
    end
    s.files = files
    ready(warning and warning .. " Showing local changes.")
  end
  if s.local_only or not s.head or (git(s.root, "remote") or "") == "" then
    return local_review()
  end
  lookup(s, "id,number,state,title,baseRefOid,headRefOid,changedFiles", function(pr)
    if not pr.id or not pr.number or not pr.headRefOid or not pr.baseRefOid or not pr.changedFiles then
      return failed("GitHub returned incomplete PR data")
    end
    s.base = git(s.root, "--no-lazy-fetch", "merge-base", pr.baseRefOid, pr.headRefOid)
    s.label = "PR #" .. pr.number .. "  " .. pr.title
    collect(s, pr, file_query, "files", function(files, err)
      if not files then
        return failed(err)
      end
      s.files, s.viewed = {}, {}
      local changes = { ADDED = "A", DELETED = "D", REMOVED = "D", RENAMED = "R" }
      for _, file in ipairs(files) do
        local state = type(file) == "table" and file.viewerViewedState
        if
          not (state == "VIEWED" or state == "UNVIEWED" or state == "DISMISSED")
          or type(file.path) ~= "string"
          or s.files[file.path]
          or type(file.changeType) ~= "string"
        then
          return failed("GitHub returned invalid PR file data")
        end
        s.files[file.path] = changes[file.changeType] or "M"
        s.viewed[file.path] = state
      end
      if #files ~= pr.changedFiles then
        return failed("GitHub returned an incomplete file list")
      end
      threads(s, pr, function(warning)
        s.threads_loaded = not warning and s.viewer ~= nil
        if not s.base then
          warning = (warning and warning .. " " or "")
            .. "PR merge base unavailable locally. Cannot compare existing files."
        end
        if pr.headRefOid ~= s.head then
          s.label = s.label .. "  (local HEAD differs from PR)"
          warning = (warning and warning .. " " or "")
            .. "Local HEAD differs from PR #"
            .. pr.number
            .. ". Thread positions may differ."
        end
        ready(warning)
      end)
    end)
  end, local_review)
end

function M.original_path(s, path)
  local status = s.files[path]
  if status == "R" or status == "C" then
    if not s.renames then
      s.renames = {}
      local changes = git(
        s.root,
        "--no-lazy-fetch",
        "diff",
        "--name-status",
        "-z",
        "-M",
        "--diff-filter=R",
        s.base,
        s.pr.headRefOid,
        "--"
      )
      for old, new in (changes or ""):gmatch("R%d+%z([^%z]+)%z([^%z]+)%z") do
        s.renames[new] = old
      end
    end
    return s.renames[path] or path
  end
  return path
end

function M.before(s, path)
  if s.files[path] == "A" then
    return ""
  end
  if s.before then
    return s.before[path]
  end
  if s.base then
    return git_raw(s.root, "--no-lazy-fetch", "cat-file", "blob", s.base .. ":" .. M.original_path(s, path))
  end
end

-- Only unchanged lines have an unambiguous counterpart on the other side.
local function map_lines(before, after)
  local hunks = vim.text.diff(before, after, { result_type = "indices" })
  return function(n)
    local offset = 0
    for _, hunk in ipairs(hunks) do
      local first, removed, _, added = unpack(hunk)
      if n < first or (removed == 0 and n == first) then
        break
      end
      if n < first + removed then
        return nil
      end
      offset = offset + added - removed
    end
    return n + offset
  end
end

function M.line_map(s, buf, path, reverse)
  local blob = git(s.root, "--no-lazy-fetch", "cat-file", "blob", s.pr.headRefOid .. ":" .. path)
  if not blob then
    return function()
      return nil
    end
  end
  local current = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  blob, current = blob:gsub("\r\n", "\n") .. "\n", current .. "\n"
  return reverse and map_lines(current, blob) or map_lines(blob, current)
end

function M.same_checkout(s)
  local head = git(s.root, "rev-parse", "--verify", "HEAD")
  local branch = git(s.root, "branch", "--show-current")
  return head
    and head == s.pr.headRefOid
    and (branch == s.branch or branch == "" and s.branch == head:sub(1, 10))
end

function M.anchor(s, buf, path, first, last, side)
  if not s.base or not s.files[path] then
    return nil, "The selected file has no PR diff"
  end
  local left = side == "LEFT"
  local start = first
  -- The overview already uses the PR commit's coordinates. Only live buffers need a translation.
  if not left and buf then
    local map = M.line_map(s, buf, path, true)
    start = map(first)
    for n = first, last do
      if not start or map(n) ~= start + n - first then
        return nil, "The selection includes local changes or missing lines"
      end
    end
  end
  local finish = start + last - first
  -- The overlay includes unsaved deletions. Only actual removals in the PR
  -- can receive a LEFT comment, even if a local deletion falls in its context.
  local old_path = s.renames and s.renames[path]
  local diff = git(
    s.root,
    "--no-lazy-fetch",
    "--literal-pathspecs",
    "diff",
    "--no-ext-diff",
    "--no-textconv",
    "--no-color",
    left and "-U0" or "-U3",
    "-M",
    s.base,
    s.pr.headRefOid,
    "--",
    path,
    old_path
  )
  for a, removed, b, added in (diff or ""):gmatch("\n@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@") do
    local line, count = left and a or b, left and removed or added
    if start >= tonumber(line) and finish < tonumber(line) + (tonumber(count) or 1) then
      side = left and "LEFT" or "RIGHT"
      return {
        path = path,
        line = finish,
        side = side,
        startLine = first < last and start or nil,
        startSide = first < last and side or nil,
      }
    end
  end
  return nil, "Select lines within a single PR diff hunk"
end

return M
