-- Simulate only the gh process. The profile drives real Git hunks, buffers, maps and local storage.
local api = vim.api
local function response(data)
  return { code = 0, stdout = vim.json.encode(data) }
end

local function check_legacy_drafts()
  local store = require("review.store")
  local root = vim.fn.tempname()
  local function load()
    local s = {
      root = root,
      pr = { id = "pr-legacy" },
      threads_loaded = true,
      threads = {
        {
          key = "survives",
          path = "session.lua",
          line = 8,
          state = "unresolved",
          comments = { { id = "published", mine = true, body = "Original" } },
        },
      },
    }
    store.open(s)
    return s
  end
  local function draft(body, id)
    return { author = "you", pending = true, body = body, id = id }
  end
  local path = load().path
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile({
    vim.json.encode({
      { thread_key = "gone", comments = { draft("One"), draft("Two") } },
      { thread_key = "survives", comments = { draft("Edit", "published"), draft("Reply") } },
    }),
  }, path)
  local s = load()
  assert(#s.threads == 4 and s.threads[1].comments[1].body == "Original")
  assert(s.threads[1].comments[2].body == "Reply")
  local function discard(t)
    store.save(s, t, t.drafts[1], nil, function(thread)
      return thread.line
    end)
  end
  discard(s.threads[1])
  s = load()
  assert(#s.threads == 4 and #s.threads[1].comments == 1, "Discarding a reply lost a detached edit")
  for _, name in ipairs({ "Two", "Edit", "One" }) do
    local target = vim.tbl_filter(function(t)
      return t.detached and t.comments[1].body == name
    end, s.threads)[1]
    assert(target and (name == "Edit" and target.path == "session.lua" or target.unknown_line))
    discard(target)
    s = load()
  end
  assert(not store.has_detached(s) and #s.threads == 1 and not next(s.changes))
  print("PASS: legacy replies, detached edits, mixed drafts and independent discard across reloads")
end

local function fixture(base, head)
  check_legacy_drafts()
  local pr = {
    id = "pr-write",
    number = 91,
    state = "OPEN",
    title = "Pending writes",
    baseRefOid = base,
    headRefOid = head,
    changedFiles = 3,
  }
  local files = {
    { path = "session.lua", changeType = "MODIFIED", viewerViewedState = "UNVIEWED" },
    { path = "legacy/old timer.lua", changeType = "DELETED", viewerViewedState = "UNVIEWED" },
    { path = "moved.lua", changeType = "RENAMED", viewerViewedState = "UNVIEWED" },
  }
  local viewer = { id = "me" }
  local server = { writes = {}, threads = {}, count = 0, submitted = 0 }
  local function thread(id, line, first)
    local t = {
      id = id,
      pullRequest = { id = pr.id },
      path = "session.lua",
      line = line,
      startLine = first,
      diffSide = "RIGHT",
      isResolved = false,
      isOutdated = false,
      viewerCanReply = true,
      viewerCanResolve = true,
      viewerCanUnresolve = true,
      comments = { nodes = {}, totalCount = 0 },
    }
    server.threads[id] = t
    return t
  end
  local published = thread("published", 3)
  published.comments = {
    totalCount = 1,
    nodes = {
      {
        id = "old",
        state = "SUBMITTED",
        viewerDidAuthor = true,
        author = { login = "me" },
        body = "Already published",
        path = "session.lua",
        line = 3,
      },
    },
  }

  function server:request(args, opts)
    if args[2] == "pr" then
      return response(pr)
    end
    if not opts.stdin and table.concat(args, " "):find("viewerViewedState") then
      local listing = { nodes = files, pageInfo = { hasNextPage = self.more_files or false } }
      return response({
        { data = { viewer = viewer, node = vim.tbl_extend("force", pr, { files = listing }) } },
      })
    end
    if not opts.stdin then
      if self.offline then
        return { code = 1, stderr = "threads offline" }
      end
      return response({
        {
          data = {
            viewer = viewer,
            node = {
              id = pr.id,
              headRefOid = head,
              baseRefOid = base,
              reviewThreads = {
                nodes = vim.tbl_values(self.threads),
                pageInfo = { hasNextPage = self.incomplete or false },
              },
            },
          },
        },
      })
    end
    assert(vim.deep_equal(args, { "gh", "api", "graphql", "--input", "-" }))
    local payload = vim.json.decode(opts.stdin)
    local vars = payload.variables
    if payload.query:match("^query ReviewState") then
      assert(vars.pr == pr.id and payload.query:find("PENDING"))
      local mine = {}
      for _, t in pairs(self.threads) do
        for _, c in ipairs(t.comments.nodes) do
          if c.state == "PENDING" then
            table.insert(mine, c)
          end
        end
      end
      if self.review then
        self.review.comments = { totalCount = #mine, nodes = mine }
      end
      local state =
        vim.tbl_extend("force", pr, { reviews = { nodes = self.review and { self.review } or {} } })
      if self.stale then
        state.headRefOid = "pushed"
      end
      local account = self.switched and { id = "other" } or viewer
      return response({ data = { viewer = account, node = state, target = self.threads[vars.target] } })
    end
    local name = assert(payload.query:match("{ (%w+)%(input:"))
    local input = vars.input
    table.insert(self.writes, { name = name, input = input })
    local result
    if name == "markFileAsViewed" or name == "unmarkFileAsViewed" then
      assert(input.pullRequestId == pr.id and input.path)
      assert(payload.query:find("pullRequest { id state headRefOid baseRefOid }", 1, true))
      assert(payload.query:find(name:sub(1, 1):upper() .. name:sub(2) .. "Input!", 1, true))
      if self.fail_view then
        return { code = 1, stderr = "view update offline" }
      end
      for _, f in ipairs(files) do
        if f.path == input.path then
          f.viewerViewedState = name == "markFileAsViewed" and "VIEWED" or "UNVIEWED"
          result = {
            pullRequest = self.pushed and vim.tbl_extend("force", pr, { headRefOid = "pushed" }) or pr,
          }
        end
      end
    elseif name == "addPullRequestReview" then
      assert(not self.review and input.pullRequestId == pr.id and input.commitOID == head and not input.event)
      self.review = {
        id = "pending-" .. #self.writes,
        state = "PENDING",
        viewerDidAuthor = true,
        body = "",
        commit = {
          oid = head,
        },
      }
      result = { pullRequestReview = self.review }
    elseif name == "addPullRequestReviewThread" or name == "addPullRequestReviewThreadReply" then
      assert(self.review and input.pullRequestReviewId == self.review.id and not input.event)
      self.count = self.count + 1
      local reply = name == "addPullRequestReviewThreadReply"
      local t = reply and assert(self.threads[input.pullRequestReviewThreadId])
        or thread("new-" .. self.count, input.line, input.startLine)
      if not reply then
        t.diffSide, t.startDiffSide, t.path = input.side, input.startSide, input.path
      end
      local item = {
        id = "draft-" .. self.count,
        state = "PENDING",
        body = input.body,
        author = { login = "me" },
        viewerDidAuthor = true,
        path = t.path,
        line = t.line,
        startLine = t.startLine,
        pullRequestReview = { id = self.review.id },
        replyTo = reply and { id = t.comments.nodes[1].id } or nil,
      }
      table.insert(t.comments.nodes, item)
      t.comments.totalCount = #t.comments.nodes
      if self.timeout then
        return { code = 124, stderr = "timeout after sending" }
      end
      result = reply and { comment = item } or { thread = t }
    elseif name == "updatePullRequestReviewComment" or name == "deletePullRequestReviewComment" then
      for _, t in pairs(self.threads) do
        for i, c in ipairs(t.comments.nodes) do
          if c.id == (input.id or input.pullRequestReviewCommentId) then
            assert(c.state == "PENDING" and c.viewerDidAuthor)
            if input.id then
              table.remove(t.comments.nodes, i)
              t.comments.totalCount = #t.comments.nodes
              if t.comments.totalCount == 0 then
                self.threads[t.id] = nil
              end
            else
              c.body = input.body
            end
            result = { pullRequestReviewComment = c }
          end
        end
      end
    elseif name == "resolveReviewThread" or name == "unresolveReviewThread" then
      local t = assert(self.threads[input.threadId])
      t.isResolved = name == "resolveReviewThread"
      result = { thread = t }
    elseif name == "submitPullRequestReview" then
      assert(input.pullRequestReviewId == self.review.id)
      self.submitted = self.submitted + 1
      for _, t in pairs(self.threads) do
        for _, c in ipairs(t.comments.nodes) do
          c.state = "SUBMITTED"
        end
      end
      local outcomes = { COMMENT = "COMMENTED", APPROVE = "APPROVED", REQUEST_CHANGES = "CHANGES_REQUESTED" }
      result = { pullRequestReview = { id = self.review.id, state = assert(outcomes[input.event]) } }
      self.review = nil
    end
    assert(result, name)
    return response({ data = { [name] = result } })
  end

  function server:test(buf, key, choose, delete, wait, overlay, warnings, tree_status)
    local function view()
      return overlay(buf)
    end
    local function at(line)
      api.nvim_win_set_cursor(0, { line, 0 })
    end
    local function save(body, failure)
      assert(vim.bo.buftype == "acwrite", vim.bo.buftype)
      local start = #warnings
      api.nvim_buf_set_lines(0, 0, -1, false, vim.split(body, "\n", { plain = true }))
      vim.cmd.write()
      wait(function()
        if api.nvim_get_current_buf() ~= buf then
          return false
        end
        if failure then
          return #warnings > start
        end
        return not view():find("◇ local") or #warnings > start
      end, "Waiting for GitHub save")
      if failure then
        assert(warnings[#warnings]:find(failure, 1, true), warnings[#warnings])
        assert(view():find("◇ local"))
      else
        assert(#warnings == start, warnings[#warnings])
      end
    end
    key(" gr")
    wait(function()
      return view():find("Already published")
    end, "Missing write fixture")
    assert(vim.fn.maparg(" gs", "n") ~= "" and vim.fn.maparg(" gR", "n") ~= "", "Missing PR actions")
    do
      local review = require("review")
      local s = review.current()
      local tick = api.nvim_buf_get_changedtick(buf)
      local function refreshed()
        wait(function()
          return not s.refreshing
        end, "Review refresh did not finish")
        assert(review.current() == s and api.nvim_buf_get_changedtick(buf) == tick and vim.bo[buf].modified)
      end
      assert(vim.fn.maparg(" gu", "n") ~= "", "Missing Space g u")
      at(4)
      self.stale = true
      key("j ga")
      local body = "Recover my reply\n**raw Markdown**"
      save(body, "PR or checkout changed")
      self.stale = false
      local saved = vim.fn.readfile(s.path)
      self.threads.published = nil
      self.offline = true
      key("j gu")
      refreshed()
      assert(warnings[#warnings]:find("threads offline") and view():find("Recover my reply"))
      assert(api.nvim_get_current_buf() == buf and vim.fn.line(".") == 4)
      self.offline = false
      self.incomplete = true
      key(" gu")
      refreshed()
      assert(warnings[#warnings]:find("incomplete thread list") and view():find("Recover my reply"))
      self.incomplete = false
      key(" gu")
      refreshed()
      assert(not view():find("Recover my reply") and warnings[#warnings]:find("Space g t"))
      key(" gs")
      assert(warnings[#warnings]:find("Space g t") and #self.writes == 0)
      key(" gt")
      local function row()
        return vim.bo.filetype == "trouble" and vim.fn.search("Recover my reply", "cw") > 0
      end
      wait(row, "Trouble lost a detached draft")
      local panel = api.nvim_get_current_win()
      assert(vim.fn.getline("."):find("detached") and vim.fn.getline("."):find("L3"))
      key("K")
      wait(function()
        return api.nvim_get_current_win() ~= panel and vim.fn.search("raw Markdown", "cw") > 0
      end, "Detached preview did not open")
      key("q")
      key(" ga")
      wait(function()
        return vim.fn.getreg("r") == body
      end, "Recovery changed the Markdown")
      key(" gd")
      wait(function()
        return vim.bo.filetype == "DressingSelect"
      end, "Expected discard confirmation")
      assert(vim.fn.getline(1):find("Cancel"))
      key("1")
      wait(row, "Cancel lost the draft")
      assert(vim.deep_equal(saved, vim.fn.readfile(s.path)))
      self.threads.published = published
      key(" gu")
      refreshed()
      wait(function()
        return view():find("Recover my reply") and vim.fn.search("Already published", "cw") > 0
      end, "Trouble did not reattach the reply")
      assert(api.nvim_get_current_win() == panel)
      self.threads.published = nil
      key(" gu")
      refreshed()
      wait(row, "Missing detached reply after second refresh")
      key(" gd")
      wait(function()
        return vim.bo.filetype == "DressingSelect"
      end, "Missing discard confirmation")
      key("2")
      wait(function()
        return #s.threads == 0
      end, "Detached draft still blocks submission")
      assert(#vim.json.decode(vim.fn.readfile(s.path)[1]) == 0 and #self.writes == 0)
      require("trouble").close("review")
      wait(function()
        return api.nvim_get_current_buf() == buf
      end, "Trouble did not return to the source")
      self.threads.published = published
      key(" gu")
      refreshed()
      assert(view():find("Already published") and not view():find("Recover my reply"))
      assert(#warnings == 6, vim.inspect(warnings))
      for i = #warnings, 1, -1 do
        warnings[i] = nil
      end
      print(
        "PASS: refresh from source, reader and Trouble, offline rollback, local reply recovery and discard"
      )
    end
    at(2)
    key(" ga")
    save("Only local", "local changes")
    assert(#self.writes == 0)
    delete("j")
    at(3)
    key("Vj ga")
    save("A range\nwith **Markdown**")
    assert(#self.writes == 2 and self.submitted == 0)
    local posted = self.writes[2].input
    assert(
      posted.path == "session.lua"
        and posted.startLine == 2
        and posted.line == 3
        and posted.startSide == "RIGHT"
        and posted.side == "RIGHT"
        and posted.body == "A range\nwith **Markdown**",
      vim.inspect(posted)
    )
    assert(view():find("L3–L4") and view():find("◇ pending"))
    at(4)
    key("j ga")
    assert(vim.fn.getline(1) == "", "Published comment opened for editing")
    save("Reply to published")
    assert(self.writes[3].input.pullRequestReviewThreadId == "published" and #self.writes == 3)
    assert(published.comments.nodes[1].body == "Already published")
    key(" gr")
    key(" gr")
    wait(function()
      return view():find("Reply to published")
    end, "GitHub reply did not survive reloading")
    at(5)
    key(" ga")
    save("Another pending")
    assert(#self.writes == 4 and self.writes[4].input.line == 4 and not self.writes[4].input.startLine)
    choose("j", "edit")
    save("Revised")
    assert(self.writes[5].input.pullRequestReviewCommentId == "draft-3" and view():find("Revised"))
    delete("j", true)
    assert(#self.writes == 5)
    delete("j")
    wait(function()
      return not view():find("Revised")
    end, "Pending deletion")
    assert(self.writes[6].input.id == "draft-3")
    self.stale = true
    key(" ga")
    save("Keep this draft", "PR or checkout changed")
    assert(#self.writes == 6)
    key(" gs")
    assert(warnings[#warnings]:find("local comments"))
    self.stale = false
    self.switched = true
    choose("j", "edit")
    save("Keep this draft", "account changed")
    self.switched = false
    local id = self.review.id
    self.review.id = vim.NIL
    choose("j", "edit")
    save("Keep this draft", "confirm a pending review")
    self.review.id = id
    assert(#self.writes == 6, "Wrote without verifying the account and pending review ID")
    choose("j", "edit")
    self.timeout = true
    save("Keep this draft", "timeout after sending")
    self.timeout = false
    choose("j", "edit")
    save("Keep this draft", "already pending")
    assert(#self.writes == 7, "Ambiguous request was posted twice")
    delete("j")
    key(" gr")
    key(" gr")
    wait(function()
      return view():find("Keep this draft")
    end, "Reconcile after timeout")
    at(4)
    local select, input = vim.ui.select, vim.ui.input
    local action = "Comment"
    vim.ui.input = function(_, callback)
      callback("Test summary")
    end
    local cancel = false
    vim.ui.select = function(items, _, callback)
      if items[1] == "Comment" then
        callback(action)
      else
        assert(items[1] == "Cancel", "Pressing Enter must not publish the review or resolve a thread")
        callback(cancel and items[1] or items[2])
      end
    end
    key("j")
    if not vim.fn.getline(2):find("Already published") then
      key("G")
    end
    key(" gR")
    wait(function()
      return published.isResolved and view():find("resolved")
    end, "Resolution")
    key("j")
    if not vim.fn.getline(1):find("resolved") then
      key("G")
    end
    key(" gR")
    wait(function()
      return not published.isResolved and not view():find("resolved")
    end, "Reopen")
    cancel = true
    key(" gs")
    assert(self.submitted == 0)
    cancel = false
    local reply = published.comments.nodes[2]
    reply.body = "Changed in the browser"
    key(" gs")
    wait(function()
      return warnings[#warnings]:find("Pending review changed")
    end, "Submitted a review that changed in the browser")
    assert(self.submitted == 0)
    reply.body = "Reply to published"
    key(" gs")
    wait(function()
      return self.submitted == 1 and not view():find("◇ pending")
    end, "Submission")
    local submitted = self.writes[#self.writes].input
    assert(submitted.event == "COMMENT" and submitted.body == "Test summary")
    for i, choice in ipairs({ "Approve", "Request changes" }) do
      action = choice
      key(" gs")
      wait(function()
        return self.submitted == i + 1
      end, "Missing " .. choice)
      assert(self.writes[#self.writes].input.event == (i == 1 and "APPROVE" or "REQUEST_CHANGES"))
    end
    vim.ui.select, vim.ui.input = select, input
    do
      local review = require("review")
      local tick = api.nvim_buf_get_changedtick(buf)
      at(1)
      key("k")
      assert(vim.bo.readonly and vim.fn.getline(".") == "return 1")
      key(" ga")
      save("Why remove this return?")
      wait(function()
        return not review.current().syncing
      end, "Saving a deleted line")
      local left = self.writes[#self.writes].input
      assert(
        left.side == "LEFT" and left.line == 1 and not left.startLine and left.path == "session.lua",
        vim.inspect(left)
      )
      key(" gu")
      wait(function()
        return not review.current().refreshing
      end, "Refreshing a deleted line")
      key("k")
      assert(vim.fn.getline("."):find("Why remove this return?", 1, true), "Lost the LEFT thread on refresh")
      key("q")
      choose("k", "reply")
      save("Following up on the old side")
      wait(function()
        return not review.current().syncing
      end, "Replying to a deleted line")
      assert(self.writes[#self.writes].input.pullRequestReviewThreadId == "new-" .. (self.count - 1))
      local s = review.current()
      local project = require("review.project")
      assert(project.before(s, "moved.lua"):find("return 4", 1, true))
      assert(not project.anchor(s, buf, "moved.lua", 1, 1, "LEFT"), "An unchanged line became a PR deletion")
      assert(project.anchor(s, buf, "moved.lua", 2, 2, "LEFT"), "Missed a removal in a renamed file")
      key(" gt")
      wait(function()
        return vim.bo.filetype == "trouble" and vim.fn.search("Why remove this return", "cw") > 0
      end, "Missing LEFT thread in Trouble")
      assert(vim.fn.getline("."):find("deleted"))
      key("<CR>")
      wait(function()
        return vim.bo.readonly and vim.fn.getline(".") == "return 1"
      end, "Trouble did not jump to the red row")
      key("q")
      require("trouble").close("review")
      assert(api.nvim_get_current_buf() == buf)
      assert(review.tree.show_deleted(s, "legacy/old timer.lua"))
      local preview = api.nvim_get_current_buf()
      assert(vim.bo.readonly and vim.fn.maparg(" ga", "n") ~= "")
      key("ggVj ga")
      assert(vim.bo.buftype == "acwrite", "Deleted file did not accept a visual comment")
      api.nvim_buf_set_lines(0, 0, -1, false, { "Removed timer range" })
      vim.cmd.write()
      wait(function()
        return not s.syncing
          and api.nvim_get_current_buf() == preview
          and overlay(preview):find("Removed timer range")
      end, "Saving a deleted file range")
      local range = self.writes[#self.writes].input
      assert(range.line == 2 and range.startLine == 1 and range.startSide == "LEFT" and range.side == "LEFT")
      assert(range.path == "legacy/old timer.lua" and vim.bo.readonly)
      key("q")
      assert(api.nvim_get_current_buf() == buf)
      assert(api.nvim_buf_get_changedtick(buf) == tick)
      print("PASS: pending LEFT comment, refresh and reply on the original line")
      local tab = api.nvim_get_current_tabpage()
      key(" go")
      local overview = api.nvim_get_current_buf()
      assert(vim.bo.filetype == "review-overview" and vim.bo.readonly, "Space g o did not open the overview")
      assert(api.nvim_get_current_tabpage() ~= tab)
      local function locate(text)
        assert(vim.fn.search("\\V" .. text, "cw") > 0, "Missing overview row " .. text)
      end
      local function note(text)
        assert(vim.bo.buftype == "acwrite", "Missing overview draft")
        api.nvim_buf_set_lines(0, 0, -1, false, { text })
        vim.cmd.write()
        wait(function()
          return api.nvim_get_current_buf() == overview
            and not s.syncing
            and vim.fn.search("\\V" .. text, "cnw") > 0
        end, "Saving overview comment " .. text)
        return self.writes[#self.writes].input
      end
      assert(vim.fn.search("unsaved line", "cnw") == 0, "Local edits leaked into the PR snapshot")
      locate("local ttl = 900")
      key("Vj ga")
      local right = note("Right side from overview")
      assert(
        right.path == "session.lua"
          and right.side == "RIGHT"
          and right.startLine == 1
          and right.startSide == "RIGHT"
          and right.line == 2,
        vim.inspect(right)
      )
      locate("return 4")
      key(" ga")
      local old = note("Original line in a rename")
      assert(old.path == "moved.lua" and old.line == 2 and old.side == "LEFT", vim.inspect(old))
      locate("Already published")
      key(" ga")
      local follow = note("Reply from overview")
      assert(follow.pullRequestReviewThreadId == "published", vim.inspect(follow))
      locate("Reply from overview")
      choose("", "edit")
      local edit = note("Edited overview reply")
      assert(edit.pullRequestReviewCommentId and edit.body == "Edited overview reply")
      key(" gu")
      wait(function()
        return not s.refreshing
      end, "Overview refresh")
      locate("Edited overview reply")
      delete("")
      wait(function()
        return not s.syncing and vim.fn.search("Edited overview reply", "cnw") == 0
      end, "Deleting overview reply")
      assert(self.writes[#self.writes].input.id == edit.pullRequestReviewCommentId)
      locate("Original line in a rename")
      locate("Right side from overview")
      locate("local token = 1")
      local location = vim.fn.line(".")
      key("<CR>")
      assert(
        api.nvim_get_current_tabpage() == tab
          and api.nvim_get_current_buf() == buf
          and vim.fn.getline(".") == "local token = 1",
        "Overview did not map past unsaved lines"
      )
      assert(api.nvim_buf_get_changedtick(buf) == tick)
      key(" go")
      assert(api.nvim_get_current_buf() == overview and vim.fn.line(".") == location)
      key("q")
      assert(api.nvim_get_current_buf() == buf and require("review").current() == s)
      print("PASS: PR overview, original and current coordinates, reply, refresh, enter and return")
    end
    do
      local s = require("review").current()
      local tree = require("nvim-tree.api").tree
      local initial, start = #warnings, #self.writes
      local tick = api.nvim_buf_get_changedtick(buf)
      local function badge(name)
        local _, mark = tree_status(name)
        return mark
      end
      local function run(keys)
        key(keys)
        wait(function()
          return not s.syncing and not s.refreshing
        end, "GitHub file progress timed out")
      end
      local function contains(text)
        return vim.fn.search("\\V" .. text, "cnw") > 0
      end
      local function progress(count)
        return vim.wo.winbar:find(count .. "/3 viewed", 1, true)
      end
      assert(vim.fn.maparg(" gv", "n") ~= "")
      self.stale = true
      run(" gv")
      assert(#self.writes == start and warnings[#warnings]:find("PR or checkout changed"))
      self.stale = false
      self.switched = true
      run(" gv")
      assert(#self.writes == start and warnings[#warnings]:find("account changed"))
      self.switched = false
      tree.open({ path = s.root })
      assert(vim.fn.search("moved.lua", "cw") > 0)
      run(" gv")
      assert(
        files[3].viewerViewedState == "VIEWED" and badge("moved.lua") == "✓",
        "Missing check on viewed rename"
      )
      assert(self.writes[#self.writes].input.path == "moved.lua" and vim.bo.filetype == "NvimTree")
      api.nvim_set_current_win(vim.fn.bufwinid(buf))
      key(" go")
      assert(progress(1) and not contains("return 4") and contains("original timeout"))
      self.fail_view = true
      run(" gv")
      assert(progress(1) and contains("original timeout") and warnings[#warnings]:find("view update offline"))
      self.fail_view = false
      assert(vim.fn.search("original timeout", "cw") > 0)
      run(" gv")
      assert(files[2].viewerViewedState == "VIEWED" and progress(2) and not contains("original timeout"))
      assert(vim.fn.getline("."):find("legacy/old timer.lua", 1, true), "Left the collapsed file")
      key("]fza")
      assert(contains("return 4") and progress(2) and files[3].viewerViewedState == "VIEWED")
      key("za")
      files[3].viewerViewedState = "DISMISSED"
      self.more_files = true
      run(" gu")
      assert(progress(2) and not contains("return 4") and warnings[#warnings]:find("incomplete file list"))
      self.more_files = false
      run(" gu")
      assert(progress(1) and contains("return 4"), "Changed file stayed folded after a push")
      key("q")
      assert(badge("moved.lua") == "↻" and badge("old timer.lua") == "✓")
      run(" gv")
      assert(api.nvim_get_current_buf() == buf and files[1].viewerViewedState == "VIEWED")
      assert(badge("session.lua") == "✓")
      key(" go")
      assert(progress(2) and not contains("local ttl"))
      assert(vim.fn.search("session.lua", "cw") > 0)
      run(" gv")
      assert(progress(1) and contains("local ttl") and self.writes[#self.writes].name == "unmarkFileAsViewed")
      self.pushed = true
      run(" gv")
      assert(progress(1) and contains("local ttl") and warnings[#warnings]:find("Space g u"))
      self.pushed = false
      files[1].viewerViewedState = "UNVIEWED"
      run(" gv")
      assert(progress(2) and vim.fn.getline("."):find("session.lua", 1, true), "Left the last file")
      key("[f")
      run(" gv")
      assert(progress(3) and not contains("return 4") and not contains("local ttl"))
      files[1].viewerViewedState = "UNVIEWED"
      run(" gu")
      assert(progress(2) and contains("local ttl"), "Unmarking in the browser left the file folded")
      key("q")
      assert(not badge("session.lua"))
      assert(api.nvim_buf_get_changedtick(buf) == tick and vim.bo[buf].modified)
      tree.close()
      assert(#warnings == initial + 5, vim.inspect(warnings))
      for i = #warnings, initial + 1, -1 do
        warnings[i] = nil
      end
      print(
        "PASS: viewed files, tree badges, fold independence, cursor position, refresh, stale head, account and write failures"
      )
    end
    key(" gr")
    assert(vim.fn.maparg(" gv", "n") == "", "Viewed mapping survived review mode")
    print(
      "PASS: pending review saves, ranges, replies, edit, deletion, stale head, timeout, resolution and submission"
    )
  end
  return server
end
return fixture
