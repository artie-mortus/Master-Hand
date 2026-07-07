-- Shared provider transport helpers. Keeps curl/stdin/auth handling out of provider logic.
local M = {}

local function config_escape(value)
  return (value:gsub("\\", "\\\\"):gsub('"', '\\"'))
end

function M.decode_response(res, timeout_ms)
  if res.code ~= 0 then
    if res.code == 124 or res.signal == 15 then
      return nil, string.format("provider request timed out after %.1fs", (timeout_ms or 0) / 1000)
    end
    local detail = res.stderr ~= "" and res.stderr or res.stdout
    return nil, detail ~= "" and detail or ("provider request failed (exit " .. tostring(res.code) .. ")")
  end
  local ok, decoded = pcall(vim.json.decode, res.stdout or "")
  if not ok then
    return nil, "provider returned invalid JSON"
  end
  if type(decoded) ~= "table" then
    return nil, "provider returned unexpected JSON type"
  end
  return decoded
end

function M.spawn(cmd, opts, on_exit)
  local ok, proc = pcall(vim.system, cmd, opts, on_exit)
  if ok then
    return proc
  end
  return nil, tostring(proc)
end

local function curl_cmd(url, body, headers)
  local cmd = { "curl", "-sS", "-X", "POST", url, "-H", "Content-Type: application/json", "--config", "-" }
  local lines = {}
  for _, header in ipairs(headers or {}) do
    table.insert(lines, string.format('header = "%s"', config_escape(header)))
  end
  table.insert(lines, string.format('data-raw = "%s"', config_escape(vim.json.encode(body))))
  return cmd, table.concat(lines, "\n") .. "\n"
end

function M.post_json(url, body, headers, timeout_ms)
  local cmd, stdin = curl_cmd(url, body, headers)
  local proc, spawn_err = M.spawn(cmd, { text = true, stdin = stdin, timeout = timeout_ms })
  if not proc then
    return nil, spawn_err
  end
  return M.decode_response(proc:wait(), timeout_ms)
end

function M.post_json_async(url, body, headers, timeout_ms, cb)
  local cmd, stdin = curl_cmd(url, body, headers)
  local proc, spawn_err = M.spawn(cmd, { text = true, stdin = stdin, timeout = timeout_ms }, function(res)
    local decoded, err = M.decode_response(res, timeout_ms)
    vim.schedule(function()
      cb(decoded, err)
    end)
  end)
  if not proc then
    vim.schedule(function()
      cb(nil, spawn_err)
    end)
  end
end

function M.get_json_async(url, headers, timeout_ms, cb)
  local cmd = { "curl", "-sS", url, "--config", "-" }
  local lines = {}
  for _, header in ipairs(headers or {}) do
    table.insert(lines, string.format('header = "%s"', config_escape(header)))
  end
  local stdin = #lines > 0 and (table.concat(lines, "\n") .. "\n") or "\n"
  local proc, spawn_err = M.spawn(cmd, { text = true, stdin = stdin, timeout = timeout_ms }, function(res)
    local decoded, err = M.decode_response(res, timeout_ms)
    vim.schedule(function()
      cb(decoded, err)
    end)
  end)
  if not proc then
    vim.schedule(function()
      cb(nil, spawn_err)
    end)
  end
end

return M
