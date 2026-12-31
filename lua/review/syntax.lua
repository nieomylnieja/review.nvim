local ts = vim.treesitter
local M = {}

-- A capture can start above the deletion, for example inside a block comment.
-- Keep byte boundaries until both the syntax and the diff have been applied.
local function collect(parser, source, lines, first, last)
  local rows = {}
  parser:parse({ first - 1, 0, last, 0 })
  parser:for_each_tree(function(tree, language)
    local lang = language:lang()
    local query = ts.query.get(lang, "highlights")
    if not query then
      return
    end
    for id, node, meta in query:iter_captures(tree:root(), source, first - 1, last) do
      local name = query.captures[id]
      if not name:match("^_") and name ~= "spell" and name ~= "nospell" then
        local range = ts.get_range(node, source, meta[id])
        local priority = tonumber(meta.priority or (meta[id] and meta[id].priority))
          or vim.hl.priorities.treesitter
        for row = math.max(first, range[1] + 1), math.min(last, range[4] + 1) do
          local start = row == range[1] + 1 and range[2] or 0
          local stop = row == range[4] + 1 and range[5] or #lines[row]
          if start < stop then
            local edges = rows[row] or {}
            rows[row] = edges
            edges[start] = edges[start] or {}
            edges[stop] = edges[stop] or {}
            table.insert(
              edges[start],
              { stop = stop, group = "@" .. name .. "." .. lang, priority = priority }
            )
          end
        end
      end
    end
  end)
  return rows
end

-- The old revision stays fixed while edits move hunks in the live buffer.
function M.rows(state, lines, first, count)
  local lang = state.lang
  if not lang or lang == "" or state.parser == false then
    return {}
  end
  local last = first + count - 1
  local cache = state.syntax
  while first <= last and cache[first] ~= nil do
    first = first + 1
  end
  if first > last then
    return cache
  end
  local ok, rows = pcall(function()
    if not state.parser then
      if not ts.language.add(lang) then
        state.parser = false
        return {}
      end
      state.parser = ts.get_string_parser(state.before, lang)
    end
    return collect(state.parser, state.before, lines, first, last)
  end)
  if not ok then
    state.parser = false
    vim.notify_once("Cannot highlight deleted " .. lang .. " code. " .. tostring(rows), vim.log.levels.WARN)
    return {}
  end
  for row = first, last do
    cache[row] = rows[row] or false
  end
  return cache
end

-- A changed span can cut through a token, or cover several tokens.
function M.chunks(text, backgrounds, edges, base)
  local chunks, active = {}, {}
  for col in pairs(edges or {}) do
    backgrounds[col] = backgrounds[col] or false
  end
  local points = vim.tbl_keys(backgrounds)
  table.sort(points)
  local background = base or "ReviewDiffDelete"
  for i, col in ipairs(points) do
    background = backgrounds[col] or background
    if edges and edges[col] then
      for j = #active, 1, -1 do
        if active[j].stop <= col then
          table.remove(active, j)
        end
      end
      for _, capture in ipairs(edges[col]) do
        local index = #active + 1
        while index > 1 and active[index - 1].priority > capture.priority do
          index = index - 1
        end
        table.insert(active, index, capture)
      end
    end
    if col < #text then
      local groups = {}
      for _, capture in ipairs(active) do
        table.insert(groups, capture.group)
      end
      -- Some injection queries supply a background of their own. Keep the deletion color on top.
      if background ~= "NONE" then
        table.insert(groups, background)
      end
      table.insert(chunks, { text:sub(col + 1, points[i + 1]), #active > 0 and groups or background })
    end
  end
  table.insert(chunks, { "", base or "ReviewDiffDelete" })
  return chunks
end

return M
