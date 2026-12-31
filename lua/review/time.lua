local M = {}

-- GitHub sends UTC. Use the same standard-time offset for both dates so local
-- daylight saving transitions do not shift the elapsed time.
local epoch = os.time({ year = 1970, month = 1, day = 1, hour = 0, isdst = false })

function M.parse(value)
  if type(value) ~= "string" then
    return
  end
  local year, month, day, hour, min, sec = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
  if year then
    return os.time({ year = year, month = month, day = day, hour = hour, min = min, sec = sec, isdst = false })
      - epoch
  end
end

local units = {
  { 365 * 86400, "year" },
  { 30 * 86400, "month" },
  { 7 * 86400, "week" },
  { 86400, "day" },
}

function M.ago(created)
  if type(created) ~= "number" then
    return ""
  end
  local seconds = os.time() - created
  if seconds < 60 then
    return "just now"
  elseif seconds < 3600 then
    return math.floor(seconds / 60) .. "m ago"
  elseif seconds < 86400 then
    return math.floor(seconds / 3600) .. "h ago"
  end
  for _, unit in ipairs(units) do
    if seconds >= unit[1] then
      local count = math.floor(seconds / unit[1])
      return count .. " " .. unit[2] .. (count == 1 and " ago" or "s ago")
    end
  end
end

return M
