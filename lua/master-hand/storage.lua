-- JSON persistence for goal/feedback in Neovim state dir.
local config = require("master-hand.config")
local M = {}

local function encode(root)
  local encoded = tostring(root or ""):gsub("[^%w%-_]", function(c)
    return string.format("%%%02X", c:byte())
  end)
  -- Deep roots can blow past filesystem NAME_MAX (255 bytes per component);
  -- keep a readable prefix and disambiguate with a hash of the full root.
  if #encoded > 120 then
    encoded = encoded:sub(1, 96) .. "-" .. vim.fn.sha256(tostring(root or "")):sub(1, 16)
  end
  return encoded
end

function M.state_file(root)
  if root == nil or root == "" then
    return vim.fn.stdpath("state") .. "/master-hand/state.json"
  end
  return vim.fn.stdpath("state") .. "/master-hand/" .. encode(root) .. ".json"
end

function M.path(root)
  return M.state_file(root)
end

-- Corrupt files decode to {} but still count as existing, so callers can tell
-- "never saved" (missing = true) apart from "unreadable" and avoid clobbering.
local function read_json(path)
  if vim.fn.filereadable(path) ~= 1 then
    return nil
  end
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
  if not ok or type(data) ~= "table" then
    return {}
  end
  return data
end

function M.load(root)
  if not config.get().storage.enabled then
    return {}, false
  end
  local data = read_json(M.state_file(root))
  if data ~= nil then
    return data, false
  end
  if root ~= nil and root ~= "" then
    local legacy = read_json(M.state_file())
    if legacy ~= nil then
      return legacy, false
    end
  end
  return {}, true
end

function M.save(data, root)
  if not config.get().storage.enabled then
    return
  end
  local p = M.state_file(root)
  vim.fn.mkdir(vim.fn.fnamemodify(p, ":h"), "p")
  vim.fn.writefile({ vim.json.encode(data or {}) }, p)
end

return M
