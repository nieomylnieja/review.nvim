-- Run $TEST_FILE after startup and turn any error into a failing exit code.
package.path = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/?.lua;" .. package.path
vim.schedule(function()
  local ok, err = xpcall(dofile, debug.traceback, vim.env.TEST_FILE)
  if not ok then
    io.stderr:write("\n" .. err .. "\n")
    vim.cmd("cquit!")
  end
  vim.cmd("qall!")
end)
