-- Remote-model context boundary. Redaction catches common secrets; this module
-- additionally limits whole classes of repository content before serialization.
local config = require("master-hand.config")
local providers = require("master-hand.providers")

local M = {}

function M.remote_mode()
  local mode = ((config.get().privacy or {}).remote_context or "metadata"):lower()
  if mode == "full" or mode == "metadata" or mode == "disabled" then
    return mode
  end
  return "metadata"
end

function M.applies()
  return providers.is_remote_model(config.get().model or {})
end

function M.status()
  if not M.applies() then
    return "local"
  end
  return M.remote_mode()
end

local function metadata_context(context)
  local out = vim.deepcopy(context or {})
  if out.current_buffer then
    out.current_buffer.text = nil
  end
  out.code = nil
  out.diff = nil
  for _, hit in ipairs(out.related or {}) do
    hit.text = nil
  end
  local index = out.repo_index
  if index then
    for _, todo in ipairs(index.todos or {}) do
      todo.text = nil
    end
  end
  return out
end

-- Return a privacy-filtered payload plus an error when remote use is disabled.
-- Callers retain goals, file names, and diagnostic counts in metadata mode so
-- suggestions remain useful without transmitting source content.
function M.payload(payload)
  if not M.applies() or M.remote_mode() == "full" then
    return payload
  end
  if M.remote_mode() == "disabled" then
    return nil, "remote model context disabled; set privacy.remote_context = 'metadata' or 'full'"
  end
  local out = vim.deepcopy(payload or {})
  if out.context then
    out.context = metadata_context(out.context)
  end
  if out.selection then
    out.selection.text = nil
  end
  if out.snippet then
    out.snippet = nil
  end
  if out.diff then
    out.diff = nil
  end
  return out
end

return M
