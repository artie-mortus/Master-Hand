-- Redact common secrets before context leaves the editor for model prompts.
local M = {}

local REDACTED = "[REDACTED]"

local secret_patterns = {
  { "-----BEGIN [A-Z ]*PRIVATE KEY-----.-----END [A-Z ]*PRIVATE KEY-----", REDACTED },
  { "sk%-[%w_%-]+", REDACTED },
  { "ghp_[%w_]+", REDACTED },
  { "github_pat_[%w_]+", REDACTED },
  { "AIza[%w_%-]+", REDACTED },
  { "xox[%w]%-[%w_%-]+", REDACTED },
  { "([%w_%-]*[Tt][Oo][Kk][Ee][Nn][%w_%-]*%s*[:=]%s*)[^%s\"',}]+", "%1" .. REDACTED },
  { "([%w_%-]*[Ss][Ee][Cc][Rr][Ee][Tt][%w_%-]*%s*[:=]%s*)[^%s\"',}]+", "%1" .. REDACTED },
  { "([%w_%-]*[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd][%w_%-]*%s*[:=]%s*)[^%s\"',}]+", "%1" .. REDACTED },
  { "([Aa][Pp][Ii][_%w%-]*[Kk][Ee][Yy][%w_%-]*%s*[:=]%s*)[^%s\"',}]+", "%1" .. REDACTED },
}

function M.text(value)
  if type(value) ~= "string" or value == "" then
    return value
  end
  local out = value
  for _, pair in ipairs(secret_patterns) do
    out = out:gsub(pair[1], pair[2])
  end
  return out
end

local function sanitize_value(value, seen)
  local kind = type(value)
  if kind == "string" then
    return M.text(value)
  end
  if kind ~= "table" then
    return value
  end
  seen = seen or {}
  if seen[value] then
    return "[CYCLE]"
  end
  seen[value] = true
  local out = {}
  for k, v in pairs(value) do
    out[sanitize_value(k, seen)] = sanitize_value(v, seen)
  end
  seen[value] = nil
  return out
end

function M.sanitize(value)
  return sanitize_value(value)
end

function M.json(value)
  return vim.json.encode(M.sanitize(value))
end

return M
