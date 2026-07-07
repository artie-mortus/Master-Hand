local M = {}

function M.run(assert_eq)
  local root = vim.fn.getcwd()
  local plugin = table.concat(vim.fn.readfile(root .. "/plugin/master-hand.lua"), "\n")
  local readme = table.concat(vim.fn.readfile(root .. "/README.md"), "\n")
  local help = table.concat(vim.fn.readfile(root .. "/doc/master-hand.txt"), "\n")

  local checked = 0
  for block in plugin:gmatch("MasterHand[%w_]*%s*=%s*%b{}") do
    local names = {}
    local canonical = block:match("(MasterHand[%w_]*)%s*=")
    if canonical then
      table.insert(names, canonical)
    end
    local aliases = block:match("aliases%s*=%s*%b{}") or ""
    for alias in aliases:gmatch('"([^"]+)"') do
      table.insert(names, alias)
    end
    local function mentioned(doc)
      for _, name in ipairs(names) do
        if doc:find(name, 1, true) then
          return true
        end
      end
      return false
    end
    assert(mentioned(readme), "README documents command/alias: " .. table.concat(names, ", "))
    assert(mentioned(help), "vimdoc documents command/alias: " .. table.concat(names, ", "))
    checked = checked + 1
  end
  assert(checked > 20, "doc drift test found command table entries")
  assert_eq(type(checked), "number", "doc drift count is numeric")
end

return M
