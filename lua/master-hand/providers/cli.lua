-- Account/custom CLI model provider helpers.
local transport = require("master-hand.providers.transport")
local state = require("master-hand.state")
local M = {}

M.account_cli_commands = {
  -- Suggestion generation must never modify the repository. The approved
  -- agent-handoff path intentionally uses a separate writable Codex command.
  codex = { "codex", "exec", "--sandbox", "read-only", "--ephemeral", "{prompt}" },
  claude = { "claude", "-p", "{prompt}" },
  gemini = { "gemini", "-p", "{prompt}" },
  pi = { "pi", "--no-tools", "--no-session", "-p", "{prompt}" },
}

local function messages_prompt(messages)
  local out = {}
  for _, msg in ipairs(messages or {}) do
    table.insert(out, string.format("%s:\n%s", msg.role or "user", msg.content or ""))
  end
  return table.concat(out, "\n\n")
end

local function argv_template(command)
  if command == nil then
    return nil
  end
  if type(command) == "string" then
    return nil, "command must be an argv table (list of strings)"
  end
  if type(command) ~= "table" or not command[1] then
    return nil, "command must be an argv table (list of strings)"
  end
  local out = vim.deepcopy(command)
  for _, arg in ipairs(out) do
    if type(arg) ~= "string" then
      return nil, "command must be an argv table (list of strings)"
    end
  end
  return out
end

local function cli_command(model, prompt)
  local cmd, err
  if model.command ~= nil then
    cmd, err = argv_template(model.command)
    if not cmd then
      return nil, nil, err
    end
  else
    cmd = M.account_cli_commands[model.provider]
  end
  if not cmd then
    return nil, nil, "model.command required for cli provider"
  end
  if model.executable and model.executable ~= "" then
    cmd[1] = model.executable
  end
  local used_prompt = false
  for i, arg in ipairs(cmd) do
    if arg == "$" then
      cmd[i] = prompt
      used_prompt = true
    elseif type(arg) == "string" and arg:find("{prompt}", 1, true) then
      cmd[i] = arg:gsub("{prompt}", function()
        return prompt
      end)
      used_prompt = true
    end
  end
  if used_prompt then
    return cmd
  end
  return cmd, prompt
end

local function decode_cli_response(res, timeout_ms, provider)
  if res.code ~= 0 then
    if res.code == 124 or res.signal == 15 then
      return nil, string.format("provider request timed out after %.1fs", (timeout_ms or 0) / 1000)
    end
    local detail = res.stderr ~= "" and res.stderr or res.stdout
    local hint = provider and M.account_cli_commands[provider] and ("; run :MHAuth " .. provider .. " login") or ""
    return nil, (detail ~= "" and detail or ("provider request failed (exit " .. tostring(res.code) .. ")")) .. hint
  end
  local content = vim.trim(res.stdout or "")
  if content ~= "" then
    return content
  end
  return nil, "cli provider returned empty output"
end

function M.complete(model, messages)
  local prompt = messages_prompt(messages)
  local cmd, stdin, err = cli_command(model, prompt)
  if not cmd then
    return nil, err
  end
  local proc, spawn_err =
    transport.spawn(cmd, { cwd = state.data.root or vim.uv.cwd(), text = true, stdin = stdin, timeout = model.timeout_ms })
  if not proc then
    return nil, spawn_err
  end
  return decode_cli_response(proc:wait(), model.timeout_ms, model.provider)
end

function M.complete_async(model, messages, cb)
  local prompt = messages_prompt(messages)
  local cmd, stdin, err = cli_command(model, prompt)
  if not cmd then
    cb(nil, err)
    return
  end
  local proc, spawn_err = transport.spawn(
    cmd,
    { cwd = state.data.root or vim.uv.cwd(), text = true, stdin = stdin, timeout = model.timeout_ms },
    function(res)
      local content, cli_err = decode_cli_response(res, model.timeout_ms, model.provider)
      vim.schedule(function()
        cb(content, cli_err)
      end)
    end
  )
  if not proc then
    vim.schedule(function()
      cb(nil, spawn_err)
    end)
  end
end

return M
