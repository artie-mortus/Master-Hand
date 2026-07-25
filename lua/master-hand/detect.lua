-- Zero-config provider detection. Cheap PATH/env checks only — no process
-- spawns, safe to run from setup(). Resolves the "detect" provider sentinel.
local M = {}

-- Test seams; override to make detection deterministic.
function M.is_executable(bin)
  return vim.fn.executable(bin) == 1
end

function M.getenv(name)
  return os.getenv(name)
end

-- Ordered preference: login-backed CLIs first (work without key setup), then
-- API keys already in the environment, then local Ollama. First hit wins.
M.checks = {
  { kind = "cli", name = "pi", model = { provider = "pi" } },
  { kind = "cli", name = "codex", model = { provider = "codex" } },
  { kind = "cli", name = "claude", model = { provider = "claude" } },
  { kind = "cli", name = "gemini", model = { provider = "gemini" } },
  { kind = "env", name = "ANTHROPIC_API_KEY", model = { provider = "anthropic", name = "claude-sonnet-4-5" } },
  { kind = "env", name = "OPENAI_API_KEY", model = { provider = "openai_compatible", name = "gpt-4.1-mini" } },
  { kind = "env", name = "OPENROUTER_API_KEY", model = { provider = "openrouter", name = "anthropic/claude-sonnet-4.5" } },
  { kind = "cli", name = "ollama", model = { provider = "auto" } },
}

-- Returns a partial model config table plus a human-readable `detected` label.
-- Nothing found degrades to provider "none": heuristics keep working and the
-- sidebar guidance points at :MHModel.
function M.detect()
  for _, check in ipairs(M.checks) do
    local hit
    if check.kind == "cli" then
      hit = M.is_executable(check.name)
    else
      local value = M.getenv(check.name)
      hit = value ~= nil and value ~= ""
    end
    if hit then
      local model = vim.deepcopy(check.model)
      model.detected = check.kind == "cli" and (check.name .. " CLI") or (check.name .. " env")
      return model
    end
  end
  return { provider = "none", detected = "no provider found" }
end

return M
