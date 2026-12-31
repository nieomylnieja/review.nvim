local project = require("review.project")
local store = require("review.store")
local M = {}

local check_query = [[
query ReviewState($pr: ID!, $target: ID!, $thread: Boolean!, $pending: Boolean!) {
  viewer { id }
  node(id: $pr) {
    ... on PullRequest {
      id state headRefOid baseRefOid
      reviews(first: 10, states: [PENDING]) @include(if: $pending) {
        nodes {
          id state viewerDidAuthor body commit { oid }
          comments(first: 100) {
            totalCount
            nodes { id state body path line startLine replyTo { id } }
          }
        }
      }
    }
  }
  target: node(id: $target) @include(if: $thread) {
    ... on PullRequestReviewThread {
      id isResolved isOutdated viewerCanReply viewerCanResolve viewerCanUnresolve
      pullRequest { id }
    }
  }
}]]

local fields = "id body state viewerDidAuthor createdAt author { login } pullRequestReview { id }"
local results = {
  addPullRequestReview = "pullRequestReview { id state viewerDidAuthor }",
  addPullRequestReviewThread = "thread { id comments(first: 1) { nodes { " .. fields .. " } } }",
  addPullRequestReviewThreadReply = "comment { " .. fields .. " }",
  updatePullRequestReviewComment = "pullRequestReviewComment { " .. fields .. " }",
  deletePullRequestReviewComment = "pullRequestReviewComment { id }",
  submitPullRequestReview = "pullRequestReview { id state }",
  resolveReviewThread = "thread { id isResolved }",
  unresolveReviewThread = "thread { id isResolved }",
  markFileAsViewed = "pullRequest { id state headRefOid baseRefOid }",
  unmarkFileAsViewed = "pullRequest { id state headRefOid baseRefOid }",
}

local function check(ok, message)
  if not ok then
    error(message, 0)
  end
  return ok
end

local function pending_id(review)
  check(
    type(review) == "table"
      and review.viewerDidAuthor == true
      and review.state == "PENDING"
      and type(review.id) == "string"
      and review.id ~= "",
    "GitHub did not confirm a pending review"
  )
  return review.id
end

local function request(s, query, variables)
  local resume = s.syncing
  project.github(
    s,
    { "api", "graphql", "--input", "-" },
    resume,
    vim.json.encode({ query = query, variables = variables })
  )
  local response, err = coroutine.yield()
  check(response and type(response.data) == "table", err or "Missing GitHub response")
  return response.data
end

local stale = "The PR or checkout changed. Reopen review mode."
local function mutate(s, name, input)
  check(project.same_checkout(s), stale)
  local input_type = name:sub(1, 1):upper() .. name:sub(2) .. "Input!"
  local query = ("mutation ReviewWrite($input: %s) { %s(input: $input) { %s } }"):format(
    input_type,
    name,
    results[name]
  )
  local result = request(s, query, { input = input })[name]
  check(type(result) == "table", "GitHub did not confirm " .. name)
  return result
end

local function same_pr(s, pr)
  return type(pr) == "table"
    and pr.id == s.pr.id
    and pr.state == "OPEN"
    and pr.headRefOid == s.pr.headRefOid
    and pr.baseRefOid == s.pr.baseRefOid
end

local function verified(s, key, pending)
  check(project.same_checkout(s), stale)
  local data =
    request(s, check_query, { pr = s.pr.id, target = key or s.pr.id, thread = key ~= nil, pending = pending })
  check(same_pr(s, data.node), stale)
  check(
    type(data.viewer) == "table" and data.viewer.id == s.viewer,
    "GitHub account changed. Reopen review mode."
  )
  return data
end

local function current(s, thread)
  check(s.threads_loaded, "Could not verify the review threads. Reopen review mode.")
  local key = thread and thread.key
  local data = verified(s, key, true)
  local pr = data.node
  if key then
    local t = data.target
    check(
      type(t) == "table" and t.id == key and t.pullRequest.id == pr.id and not t.isOutdated,
      "The GitHub thread moved or disappeared. Reopen review mode."
    )
  end
  local pending
  for _, review in ipairs(pr.reviews.nodes) do
    if review.viewerDidAuthor then
      check(not pending, "Multiple pending reviews. Check GitHub.")
      pending_id(review)
      pending = review
    end
  end
  return pending, data.target
end

-- Serialize writes per worktree. gh runs asynchronously so navigation stays responsive.
local function run(s, draft, action)
  if s.syncing or s.refreshing then
    return vim.notify("A GitHub review operation is still running", vim.log.levels.WARN)
  end
  if s.stopped or not s.pr or s.demo or s.local_only then
    return
  end
  local co = coroutine.create(action)
  local function advance(...)
    local ok, err = coroutine.resume(co, ...)
    if coroutine.status(co) == "dead" then
      s.syncing = nil
    end
    if not ok then
      local prefix = draft and "Draft saved locally. " or "GitHub review. "
      vim.notify(prefix .. tostring(err), vim.log.levels.WARN)
    end
  end
  s.syncing = advance
  advance()
end

function M.toggle_viewed(s, path, redraw)
  if not (s.viewed and s.viewed[path]) then
    return vim.notify("Select a changed file in this PR")
  end
  run(s, false, function()
    local mark = s.viewed[path] ~= "VIEWED"
    verified(s, nil, false)
    local result = mutate(s, mark and "markFileAsViewed" or "unmarkFileAsViewed", {
      pullRequestId = s.pr.id,
      path = path,
    })
    -- GitHub accepts a path without an expected head. A push can race the write.
    check(
      same_pr(s, result.pullRequest),
      "Could not confirm the viewed state. Refresh with " .. require("review.keys").hint("gu") .. "."
    )
    s.viewed[path] = mark and "VIEWED" or "UNVIEWED"
    redraw(mark)
  end)
end

local function comments(review)
  if not review then
    return {}
  end
  check(
    review.comments.totalCount == #review.comments.nodes,
    "Too many pending comments to verify. Use GitHub."
  )
  return review.comments.nodes
end

local function find(review, id)
  for _, c in ipairs(comments(review)) do
    if c.id == id and c.state == "PENDING" then
      return c
    end
  end
end

local function ensure_review(s, review)
  if review then
    local commit = review.commit
    check(
      not commit or commit == vim.NIL or commit.oid == s.pr.headRefOid,
      "Your pending review belongs to an older commit. Check GitHub."
    )
    return review.id
  end
  -- Omitting event creates an unpublished review. Never omit its ID on a reply.
  local created = mutate(s, "addPullRequestReview", {
    pullRequestId = s.pr.id,
    commitOID = s.pr.headRefOid,
  }).pullRequestReview
  return pending_id(created)
end

-- Pending comments omit the diff side. A loaded thread can disambiguate
-- equal line numbers. Keep the duplicate guard for unconfirmed writes.
local function same_side(s, id, side)
  for _, t in ipairs(s.threads) do
    local root = t.originals and t.originals[1]
    if root and root.id == id then
      return (t.side or "RIGHT") == side
    end
  end
  return true
end

function M.save(s, thread, draft, position, redraw)
  run(s, true, function()
    local review, target = current(s, thread)
    local result, key = nil, thread.key
    if draft.id then
      local original = find(review, draft.id)
      check(original and review.id == draft.review_id, "Only your pending comments can be edited.")
      check(
        original.body == draft.previous_body or original.body == draft.body,
        "Comment changed on GitHub. Discard the local edit and reopen review mode."
      )
      if original.body == draft.body then
        result = vim.deepcopy(draft)
        result.previous_body, result.unsynced = nil, nil
      else
        local updated = mutate(s, "updatePullRequestReviewComment", {
          pullRequestReviewCommentId = draft.id,
          body = draft.body,
        }).pullRequestReviewComment
        check(type(updated) == "table" and updated.id == draft.id, "GitHub did not confirm the edit")
        result = project.comment(updated)
        check(result.review_id == review.id, "GitHub did not confirm the pending review")
      end
    else
      local root = key and thread.originals[1].id
      for _, c in ipairs(comments(review)) do
        local reply = type(c.replyTo) == "table" and c.replyTo.id or nil
        local same_place = key and reply == root
          or not key
            and not reply
            and c.path == thread.path
            and c.line == draft.anchor.line
            and tonumber(c.startLine) == draft.anchor.startLine
            and same_side(s, c.id, draft.anchor.side)
        check(
          not (same_place and c.body == draft.body),
          "This comment is already pending on GitHub. Reopen review mode and discard the local copy."
        )
      end
      if key then
        check(target.viewerCanReply, "You cannot reply to this thread.")
      end
      local id = ensure_review(s, review)
      if key then
        result = project.comment(mutate(s, "addPullRequestReviewThreadReply", {
          pullRequestReviewId = id,
          pullRequestReviewThreadId = key,
          body = draft.body,
        }).comment)
      else
        local created = mutate(
          s,
          "addPullRequestReviewThread",
          vim.tbl_extend("force", draft.anchor, {
            pullRequestReviewId = id,
            body = draft.body,
          })
        ).thread
        check(type(created) == "table" and type(created.id) == "string", "Missing GitHub thread ID")
        key = created.id
        result = project.comment(created.comments.nodes[1])
      end
      check(result.review_id == id, "GitHub did not confirm the pending review")
    end
    check(
      type(result.id) == "string" and result.mine and result.pending,
      "GitHub did not confirm a pending comment"
    )
    store.accept(s, thread, draft, result, key, position)
    redraw()
  end)
end

function M.delete(s, thread, comment, redraw)
  run(s, false, function()
    local review = current(s, thread)
    local original = find(review, comment.id)
    check(
      original and review.id == comment.review_id and original.body == comment.body,
      "The pending comment changed. Reopen review mode."
    )
    local removed = mutate(s, "deletePullRequestReviewComment", { id = comment.id })
    local deleted = removed.pullRequestReviewComment
    check(type(deleted) == "table" and deleted.id == comment.id, "GitHub did not confirm deletion")
    store.remove_remote(s, thread, comment)
    redraw()
  end)
end

function M.resolve(s, thread, redraw)
  local resolved = thread.state == "resolved"
  local verb = resolved and "Reopen" or "Resolve"
  vim.ui.select({ "Cancel", verb }, { prompt = verb .. " thread on GitHub?" }, function(choice)
    if choice ~= verb then
      return
    end
    run(s, false, function()
      local _, t = current(s, thread)
      check(t.isResolved == resolved, "Thread state changed. Reopen review mode.")
      check(
        resolved and t.viewerCanUnresolve or not resolved and t.viewerCanResolve,
        "You cannot change this thread's resolution."
      )
      local result =
        mutate(s, resolved and "unresolveReviewThread" or "resolveReviewThread", { threadId = thread.key })
      check(
        result.thread.id == thread.key and result.thread.isResolved == not resolved,
        "GitHub did not confirm the thread state"
      )
      thread.state, thread.folded = resolved and "unresolved" or "resolved", not resolved
      redraw()
    end)
  end)
end

local events = { Comment = "COMMENT", Approve = "APPROVE", ["Request changes"] = "REQUEST_CHANGES" }
local outcomes = { Comment = "COMMENTED", Approve = "APPROVED", ["Request changes"] = "CHANGES_REQUESTED" }

-- Submission publishes the entire review, including comments written in a browser.
-- Recheck the exact set that the user saw before accepting their confirmation.
local function pending(s)
  local drafts = {}
  check(not s.refreshing, "Wait for the review to finish refreshing")
  check(not s.draft, "Finish your current draft before submitting")
  check(
    not store.has_detached(s),
    "Recover or discard detached drafts in Trouble ("
      .. require("review.keys").hint("gt")
      .. ") before submitting"
  )
  check(not next(s.changes), "Save or discard local edits and replies before submitting")
  for _, t in ipairs(s.threads) do
    check(not t.personal, "Save or discard local comments before submitting")
    for _, c in ipairs(t.comments) do
      if c.mine and c.pending then
        drafts[c.id] = c
      end
    end
  end
  return drafts
end

function M.submit(s)
  local ok, drafts = pcall(pending, s)
  if not ok then
    return vim.notify(drafts, vim.log.levels.WARN)
  end
  local count = vim.tbl_count(drafts)
  local label = ("PR #%d · %d pending"):format(s.pr.number, count)
  vim.ui.select({ "Comment", "Approve", "Request changes" }, { prompt = label }, function(choice)
    if not choice or s.stopped then
      return
    end
    vim.ui.input({ prompt = "Review summary (Enter to skip) " }, function(body)
      if not body or s.stopped then
        return
      end
      if not body:find("%S") and (choice == "Request changes" or (choice == "Comment" and count == 0)) then
        return vim.notify("Add a review summary for this action", vim.log.levels.WARN)
      end
      local prompt = ("%s · %s · publish on GitHub?"):format(label, choice)
      -- A filterable picker can accept Enter before it finishes filtering.
      vim.ui.select({ "Cancel", "Submit" }, { prompt = prompt }, function(answer)
        if answer ~= "Submit" then
          return
        end
        run(s, false, function()
          local review = current(s)
          local changed = "Pending review changed. Reopen review mode before submitting."
          check(vim.deep_equal(drafts, pending(s)) and #comments(review) == count, changed)
          for _, item in ipairs(comments(review)) do
            local c = drafts[item.id]
            check(c and c.review_id == review.id and c.body == item.body, changed)
          end
          check(
            not review or not review.body:find("%S") or review.body == body,
            "The pending review has a summary on GitHub. Check it there before submitting."
          )
          local id = ensure_review(s, review)
          local result = mutate(s, "submitPullRequestReview", {
            pullRequestReviewId = id,
            event = events[choice],
            body = body:find("%S") and body or nil,
          }).pullRequestReview
          check(
            type(result) == "table" and result.id == id and result.state == outcomes[choice],
            "Check submission on GitHub"
          )
          for _, c in pairs(drafts) do
            c.pending = false
          end
          local ui = require("review.ui")
          for buf in pairs(s.buffers) do
            if vim.api.nvim_buf_is_loaded(buf) then
              ui.draw(s, buf)
            end
          end
          if s.reader then
            s.reader.refresh()
          end
          ui.threads_changed()
          vim.notify("Submitted review on PR #" .. s.pr.number)
        end)
      end)
    end)
  end)
end

return M
