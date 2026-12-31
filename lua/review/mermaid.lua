local M = {}
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")

-- Run one background process per comment. The fenced source stays visible until it finishes.
function M.render(blocks, doc)
  local sources = vim.tbl_map(function(block)
    return table.concat(block.source_lines, "\n")
  end, blocks)
  local function finish(result)
    local ok, diagrams = pcall(vim.json.decode, result.stdout or "")
    if result.code ~= 0 or not ok or type(diagrams) ~= "table" then
      vim.notify_once("Mermaid preview failed. " .. vim.trim(result.stderr or ""), vim.log.levels.WARN)
    else
      -- Replace from the bottom so the library's original line numbers stay valid.
      for i = #blocks, 1, -1 do
        local lines = diagrams[i]
        if
          type(lines) == "table"
          and #lines > 0
          and vim.iter(lines):all(function(line)
            return not line:find("%c") and vim.fn.strdisplaywidth(line) <= doc.width
          end)
        then
          local start = blocks[i].start_line + 1
          for _ = start, blocks[i].end_line + 1 do
            table.remove(doc.rows, start)
          end
          for j = #lines, 1, -1 do
            table.insert(doc.rows, start, { { lines[j], "ReviewDiagram" } })
          end
        end
      end
    end
    doc.pending = false
    if doc.refresh then
      doc.refresh()
      doc.refresh = nil
    end
  end
  local ok, err = pcall(vim.system, { "bun", "--no-install", "--no-env-file", root .. "/mermaid.mjs" }, {
    cwd = root,
    stdin = vim.json.encode({ sources = sources, width = doc.width }),
    text = true,
    timeout = 3000,
  }, vim.schedule_wrap(finish))
  if not ok then
    vim.schedule(function()
      finish({ code = 1, stderr = tostring(err) })
    end)
  end
end

return M
