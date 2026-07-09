-- :checkhealth master-hand diagnostics. Read-only, no network calls.
local config = require("master-hand.config")
local auth = require("master-hand.auth")

local M = {}

local function h()
  return vim.health or require("health")
end

local function executable(name)
  return name and name ~= "" and vim.fn.executable(name) == 1
end

local function tool(name, ok_msg, warn_msg)
  if executable(name) then
    h().ok(ok_msg or (name .. " found"))
  else
    h().warn(warn_msg or (name .. " not found"))
  end
end

local function repo_root()
  if vim.fs and vim.fs.root then
    return vim.fs.root(vim.uv.cwd(), ".git")
  end
  local found = vim.fn.finddir(".git", ".;")
  if found == "" then
    return nil
  end
  return vim.fn.fnamemodify(found, ":h")
end

local function model_executable(model)
  if model.executable and model.executable ~= "" then
    return model.executable
  end
  if type(model.command) == "table" and model.command[1] then
    return model.command[1]
  end
  if model.provider == "cli" then
    return nil
  end
  return model.provider
end

local function check_model()
  local model = config.get().model or {}
  local provider = model.provider or "?"
  h().info("model provider: " .. tostring(provider))
  if provider == "none" then
    h().info("model calls disabled (provider=none)")
    return
  end
  if auth.is_account_provider(provider) then
    local exe = model_executable(model)
    if executable(exe) then
      h().ok("model executable found: " .. exe)
    else
      h().warn("model executable missing: " .. tostring(exe or "configure model.command"))
    end
    h().info("model auth: " .. auth.status(model))
    if provider == "pi" then
      local fallback = model.fallback or {}
      if fallback.provider == "ollama-cloud" and (not fallback.name or fallback.name == "") then
        h().warn("Ollama Cloud fallback has no model; set model.fallback.name before Pi fallback can run")
      end
    end
    return
  end
  local status = auth.status(model)
  if status:find("auth=missing", 1, true) then
    h().warn("model auth: " .. status)
  else
    h().ok("model auth: " .. status)
  end
end

local function check_agent()
  local agent = config.get().agent or {}
  if not agent.enabled then
    h().info("agent handoff disabled")
    return
  end

  local adapter = agent.adapter or "auto"
  h().info("agent adapter: " .. adapter)
  if adapter == "auto" then
    h().info("auto adapter selects tmux, zellij, or terminal at dispatch time")
    for _, name in ipairs({ "tmux", "zellij", "pi", "codex" }) do
      if executable(name) then
        h().ok("optional agent executable found: " .. name)
      else
        h().warn("optional agent executable missing: " .. name)
      end
    end
    return
  end

  local required = nil
  if adapter == "tmux" then
    required = "tmux"
  end
  if adapter == "zellij" then
    required = "zellij"
  end
  if adapter == "codex" then
    required = "codex"
  end
  if adapter == "pi" or adapter == "terminal" then
    required = agent.executable or "pi"
  end
  if type(agent.command) == "table" and agent.command[1] then
    required = agent.command[1]
  end
  if required then
    if executable(required) then
      h().ok("agent executable found: " .. required)
    else
      h().warn("agent executable missing: " .. required)
    end
  end
end

local function check_storage()
  if not (config.get().storage or {}).enabled then
    h().info("storage disabled")
    return
  end
  local dir = vim.fn.stdpath("state")
  if vim.fn.filewritable(dir) == 2 then
    h().ok("state directory writable: " .. dir)
  else
    h().warn("state directory is not writable: " .. dir)
  end
end

function M.check()
  h().start("master-hand")
  if vim.fn.has("nvim-0.10") == 1 then
    h().ok("Neovim 0.10+ detected")
  else
    h()["error"]("Neovim 0.10+ required")
  end

  if executable("git") then
    h().ok("git found")
    if not repo_root() then
      h().warn("not inside a git repo; context will be limited")
    end
  else
    h()["error"]("git not found; repo context will not work")
  end

  tool("rg", "rg found", "rg not found; repo search and related-file context will be limited")
  tool("curl", "curl found", "curl not found; API providers will not work")
  tool("ollama", "ollama found", "ollama not found; local Ollama models will not work")
  check_model()
  check_agent()
  check_storage()
end

return M
