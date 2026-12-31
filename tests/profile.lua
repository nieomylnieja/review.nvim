local api = vim.api
assert(#api.nvim_list_uis() == 0 and vim.env.MYVIMRC, "Use nvim --headless -c 'luafile tests/profile.lua'")
local suite = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/demo.lua"

-- Loading a file can now start a background PR lookup, including in the real dotfiles.
local system = vim.system
vim.system = function(cmd, opts, callback)
  if cmd[1] == "gh" then
    callback({ code = 1, stderr = "no pull requests found" })
    return { kill = function() end }
  end
  return system(cmd, opts, callback)
end

api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    vim.schedule(function()
      local ok, err = xpcall(function()
        dofile(suite)
      end, debug.traceback)
      if not ok then
        io.stderr:write(err .. "\n")
        vim.cmd("cquit!")
      end
      io.stdout:write("PASS: personal Neovim profile " .. vim.env.MYVIMRC .. "\n")
      vim.cmd("qa!")
    end)
  end,
})
