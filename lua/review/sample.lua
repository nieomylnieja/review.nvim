local M = {}
M.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h") .. "/demo"

function M.open()
  local buf = vim.api.nvim_buf_get_name(0)
  if not vim.startswith(buf, M.root .. "/") and (buf ~= "" or vim.bo.modified or vim.fn.winnr("$") > 1) then
    vim.cmd.tabnew()
  end
  vim.cmd.tcd(vim.fn.fnameescape(M.root))
  if vim.api.nvim_buf_get_name(0) ~= M.root .. "/session.go" then
    vim.cmd.edit("session.go")
  end
  vim.fn.search("idleTimeout", "cw")
end

function M.threads(path, line, count)
  local now = os.time()
  local threads = {
    {
      path = path,
      key = path .. ":mira:" .. line,
      line = line,
      state = "unresolved",
      comments = {
        {
          author = "mira",
          created_at = now - 86400,
          body = "Can we warn users before the session expires?\n![session-expired.png](session-expired.png)",
        },
        {
          author = "leo",
          created_at = now - 3 * 3600,
          body = "Yes. We should preserve any unsaved input, too.",
        },
      },
    },
  }
  if count >= line + 2 then
    table.insert(threads, {
      path = path,
      key = path .. ":sam:" .. (line + 2),
      line = line + 2,
      state = "resolved",
      comments = { { author = "sam", created_at = now - 2 * 86400, body = "The new test covers this case." } },
    })
  end
  if count >= line + 4 then
    table.insert(threads, {
      path = path,
      line = line + 4,
      key = path .. ":" .. (line + 4),
      example = true,
      state = "pending",
      comments = {
        {
          author = "you",
          created_at = now - 15 * 60,
          body = "Should we return the remaining time, too?",
          pending = true,
        },
      },
    })
  end
  return threads
end

function M.load(s)
  s.label = "Go review demo"
  s.files = { ["session.go"] = "M", ["session_test.go"] = "A", ["expired.go"] = "D" }
  s.before = {
    ["expired.go"] = [[package session

import "time"

func expired(lastActive, now time.Time) bool {
	return now.Sub(lastActive) >= idleTimeout
}
]],
    ["session.go"] = [[// Package session tracks the idle time before a user must sign in again.
package session

import "time"

// Check reports the session status at now.
func Check(lastActive, now time.Time) Status {
	remaining := idleTimeout - now.Sub(lastActive)
	switch {
	case remaining < 0:
		return Expired
	default:
		return Active
	}
}
]],
  }
  local lines = vim.fn.readfile(M.root .. "/session.go")
  for i, line in ipairs(lines) do
    if line:find("idleTimeout", 1, true) then
      s.threads = M.threads("session.go", i, #lines)
      break
    end
  end
  -- The pending example stays last so new drafts appear above it.
  table.insert(s.threads, #s.threads, {
    path = "session_test.go",
    key = "session_test.go:mira:8",
    line = 8,
    state = "unresolved",
    comments = {
      {
        author = "mira",
        created_at = os.time() - 3 * 3600,
        body = [[### Idle timeout
Does `Check` warn the user **before** the session expires?

```mermaid
flowchart LR
  A[Active] --> B[Expiring] --> C[Expired]
```

- [x] Warn after 14 minutes
- [ ] Keep unsaved input when the session expires
![session-expired.png](session-expired.png)]],
      },
    },
  })
end

return M
