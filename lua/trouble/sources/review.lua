local Item = require("trouble.item")
local M = {}

local function session()
  return require("review").current() or require("review.passive").listed()
end

local function action(desc, opts)
  return {
    desc = desc,
    action = function(view, ctx)
      local item = ctx.item or (ctx.node and ctx.node.item)
      if not item then
        return
      end
      local s = session()
      local t = item.thread
      if not s or not vim.tbl_contains(s.threads, t) then
        return
      end
      local ui = require("review.ui")
      if opts.copy or opts.discard then
        if not ctx.item or not t.detached then
          return vim.notify("Select a detached draft in Trouble")
        end
        if opts.discard then
          if s.passive then
            return vim.notify("Start review mode to discard a draft")
          end
          return ui.discard_detached(s, t)
        end
        vim.fn.setreg("r", t.comments[1].body, "v")
        return vim.notify(
          ("Copied Markdown to register r. Press %s on a source line, then Ctrl-r r in Insert mode."):format(
            require("review.keys").hint("ga")
          )
        )
      end
      if
        opts.peek
        or (s.passive and ctx.item and (t.side == "LEFT" or vim.fn.filereadable(item.filename) == 0))
      then
        return ui.peek(s, t)
      end

      if s.files[t.path] == "D" then
        local main = view:main()
        if not require("review.tree").show_deleted(s, t.path, main and main.win, opts) then
          return
        end
      elseif t.unknown_line or vim.fn.filereadable(item.filename) == 0 then
        return vim.notify("File unavailable. Press K to read the discussion.")
      else
        if s.close_preview then
          s.close_preview()
        end
        view:jump({ filename = item.filename, pos = { 1, 0 } }, opts)
        -- Gitsigns can attach after the first jump. Map PR lines before placing the cursor.
        local buf = vim.api.nvim_get_current_buf()
        if s.passive and ctx.item and t.buf ~= buf then
          require("review.passive").draw(s, buf)
        end
      end
      if opts.close then
        view:close()
      end
      local first = ctx.item and ui.thread_range(t) or 1
      if ctx.item and t.side == "LEFT" and not t.unavailable and s.files[t.path] ~= "D" then
        return require("review.navigation").jump_deleted(s, first, ui)
      end
      vim.api.nvim_win_set_cursor(0, { math.min(first, vim.api.nvim_buf_line_count(0)), 0 })
      vim.cmd("normal! zzzv")
      -- The list can leave too few rows below the centered line for the discussion.
      if ctx.item then
        ui.reveal(s, t)
      end
    end,
  }
end

local jump = action("Jump to thread", {})
local preview = action("Preview discussion", { peek = true })
M.config = {
  modes = {
    review = {
      desc = "Review threads",
      source = "review",
      groups = { { "filename", format = "{file_icon} {review_path:Title} {count}" } },
      sort = { "filename", "pos", "index" },
      max_items = math.huge,
      auto_preview = false,
      focus = true,
      -- A focused preview would otherwise move the selection back to the source file.
      follow = false,
      events = {
        { event = "User", pattern = "ReviewThreadsChanged" },
        { event = "TextChanged", main = true },
        "BufEnter",
      },
      format = "{span:ReviewTime} {state} {author:ReviewAuthor} {age:ReviewTime} {replies:ReviewOpen} {text:ReviewComment}",
      formatters = {
        state = function(ctx)
          return { text = ctx.value, hl = ctx.item.color }
        end,
      },
      keys = {
        ["<cr>"] = jump,
        ["<2-leftmouse>"] = jump,
        ["<c-s>"] = action("Jump in split", { split = true }),
        ["<c-v>"] = action("Jump in vertical split", { vsplit = true }),
        o = action("Jump and close", { close = true }),
        K = preview,
        p = preview,
        ["<leader>ga"] = action("Copy detached draft to register r", { copy = true }),
        ["<leader>gd"] = action("Discard detached draft", { discard = true }),
        ["<leader>gu"] = {
          action = function()
            require("review").refresh()
          end,
          desc = "Refresh review",
        },
        P = false,
      },
    },
  },
}

function M.get(cb)
  local s = session()
  local items = {}
  if not s then
    return cb(items)
  end
  local ui = require("review.ui")
  local time = require("review.time")
  local signs = require("review.signs")
  for index, t in ipairs(s.threads) do
    local c = t.comments[1]
    if c then
      local first, last = ui.thread_range(t)
      local color = signs.group(t)
      local state = t.state == "unresolved" and "open" or t.state
      if t.detached then
        state = "detached"
      elseif s.files[t.path] == "D" or (t.side == "LEFT" and not t.unavailable) then
        state = "deleted"
      elseif t.unavailable and state ~= "outdated" then
        state = "unavailable"
      end
      if color == "ReviewPending" and not t.detached then
        local label = s.pr and #t.drafts > 0 and "local" or "pending"
        state = (state == "open" or state == "pending") and label or state .. " · " .. label
      end
      local replies = #t.comments - 1
      if t.omitted_replies then
        -- The last loaded row stands in for all replies past GitHub's page limit.
        replies = replies - 1 + t.omitted_replies
      end
      items[#items + 1] = Item.new({
        id = t.key or tostring(t),
        source = "review",
        filename = s.root .. "/" .. t.path,
        pos = { first, 0 },
        end_pos = { last, 0 },
        item = {
          thread = t,
          index = index,
          review_path = t.path,
          span = t.unknown_line and (c.id and "edit" or "reply")
            or first == last and "L" .. first
            or ("L%d–L%d"):format(first, last),
          state = state,
          color = color,
          author = "@" .. c.author,
          age = time.ago(c.created_at),
          replies = replies > 0 and "↳ " .. replies or "",
          text = vim.trim(c.body):match("[^\r\n]*"):gsub("^#+%s+", ""),
        },
      })
    end
  end
  cb(items)
end

return M
