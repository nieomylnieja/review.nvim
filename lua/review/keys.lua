local M = {}

-- Spell out a leader mapping for a message, such as "Space g t".
function M.hint(keys)
  local leader = vim.g.mapleader
  if not leader or leader == "" then
    leader = "\\"
  end
  local parts = vim.split(keys, "")
  table.insert(parts, 1, leader == " " and "Space" or leader:match("^%p$") or vim.fn.keytrans(leader))
  return table.concat(parts, " ")
end

return M
