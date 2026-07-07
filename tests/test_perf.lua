local M = {}

function M.run()
  local config = require("master-hand.config")
  local index = require("master-hand.index")
  config.setup({ storage = { enabled = false }, context = { index = { max_files = 250, max_file_bytes = 2048 } } })

  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. "/lua", "p")
  local files = {}
  for i = 1, 200 do
    local file = string.format("lua/perf_%03d.lua", i)
    files[#files + 1] = file
    vim.fn.writefile({ "local M = {}", "function M.run() return " .. i .. " end", "return M" }, root .. "/" .. file)
  end

  local start = vim.uv.hrtime()
  local idx = index.build(root, files)
  local elapsed_ms = (vim.uv.hrtime() - start) / 1000000
  assert(idx.files_seen == #files, "perf index sees synthetic files")
  assert(idx.languages.Lua == #files, "perf index counts Lua files")
  assert(elapsed_ms < 1000, string.format("index build too slow: %.1fms", elapsed_ms))
  vim.fn.delete(root, "rf")
end

return M
