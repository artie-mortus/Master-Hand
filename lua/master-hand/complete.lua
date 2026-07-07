-- Command-line completion for :MHModel / :MHAuth. Position-aware, never blocks:
-- installed ollama model names and API-provider model lists come from session
-- caches refreshed in the background.
local providers = require("master-hand.providers")

local M = {}

local provider_names = {
  "auto",
  "none",
  "ollama",
  "ollama-cloud",
  "openai",
  "anthropic",
  "openrouter",
  "openai_compatible",
  "codex",
  "claude",
  "gemini",
  "pi",
  "cli",
}

local model_key_stubs = {
  "provider=",
  "model=",
  "selection=",
  "cloud_policy=",
  "ranking_max_tokens=",
  "endpoint=",
  "api_key_env=",
  "api_key=",
  "executable=",
  "command=",
  "login_command=",
}

local kv_values = {
  provider = provider_names,
  selection = { "auto", "fixed" },
  cloud_policy = { "fallback", "best" },
}

local auth_items = {
  "openai",
  "openrouter",
  "anthropic",
  "ollama-cloud",
  "codex",
  "claude",
  "gemini",
  "pi",
  "cli",
  "login",
  "env:OPENAI_API_KEY",
  "env:OPENROUTER_API_KEY",
  "env:ANTHROPIC_API_KEY",
  "env:OLLAMA_API_KEY",
  "clear",
}

-- Session cache of installed ollama model names; populated asynchronously.
M._ollama_cache = {}
local ollama_refreshed = false
local ollama_inflight = false

local function complete_from(items, arglead)
  local out = {}
  for _, item in ipairs(items) do
    if item:find(arglead, 1, true) == 1 then
      table.insert(out, item)
    end
  end
  return out
end

-- Test/setup seam: inject known ollama model names and skip background refresh.
function M.set_ollama_cache(names)
  M._ollama_cache = names or {}
  ollama_refreshed = true
end

-- Refresh the cache in the background at most once per session, unless it is empty.
function M.refresh_ollama_cache(force)
  if ollama_inflight then
    return
  end
  if ollama_refreshed and not force and #M._ollama_cache > 0 then
    return
  end
  ollama_inflight = true
  ollama_refreshed = true
  providers.list_ollama_models(function(names)
    M._ollama_cache = names or {}
    ollama_inflight = false
  end)
end

local function ollama_complete(arglead)
  if #M._ollama_cache == 0 then
    M.refresh_ollama_cache()
    return {}
  end
  return complete_from(M._ollama_cache, arglead)
end

-- Session caches of API-provider model ids, keyed by picker label; populated
-- asynchronously from the provider's model-list endpoint (see providers.list_models),
-- so newly released models complete without a plugin update. First Tab on a cold
-- cache kicks off the fetch and returns nothing; the next Tab completes.
M._models_cache = {}
local models_refreshed = {}
local models_inflight = {}

-- Fetch defaults per picker label; auth.key fills in the default key env.
local model_probes = {
  anthropic = { provider = "anthropic" },
  openrouter = { provider = "openrouter" },
  openai = { provider = "openai_compatible" },
  openai_compatible = { provider = "openai_compatible" },
  ["ollama-cloud"] = { provider = "ollama", endpoint = "https://ollama.com/api/chat" },
}

local function probe_model_for(provider)
  local probe = vim.deepcopy(model_probes[provider])
  if not probe then
    return nil
  end
  -- Reuse the live config's endpoint/key env when it points at the same provider,
  -- so custom openai_compatible deployments list their own models.
  local model = require("master-hand.config").get().model or {}
  if model.provider == probe.provider then
    probe.endpoint = model.endpoint or probe.endpoint
    probe.api_key_env = model.api_key_env
  end
  return probe
end

-- Test/picker seam: seed a provider's model cache directly.
function M.set_models_cache(provider, names)
  M._models_cache[provider] = names or {}
  models_refreshed[provider] = true
end

function M.refresh_models_cache(provider, force)
  local probe = probe_model_for(provider)
  if not probe or models_inflight[provider] then
    return
  end
  if models_refreshed[provider] and not force and #(M._models_cache[provider] or {}) > 0 then
    return
  end
  models_inflight[provider] = true
  models_refreshed[provider] = true
  providers.list_models(probe, function(items)
    local ids = {}
    for _, item in ipairs(items or {}) do
      table.insert(ids, item.id)
    end
    M._models_cache[provider] = ids
    models_inflight[provider] = nil
  end)
end

local function models_complete(provider, arglead)
  local cached = M._models_cache[provider] or {}
  if #cached == 0 then
    M.refresh_models_cache(provider)
    return {}
  end
  return complete_from(cached, arglead)
end

-- Positional args already completed before the word under the cursor.
local function positional_context(arglead, cmdline)
  local parts = vim.split(cmdline or "", "%s+", { trimempty = true })
  table.remove(parts, 1) -- command name
  if arglead ~= "" and #parts > 0 then
    table.remove(parts)
  end
  return parts
end

local function complete_positional(prev, arglead)
  local pos = #prev + 1
  if pos == 1 then
    local items = {}
    vim.list_extend(items, provider_names)
    vim.list_extend(items, { "fixed", "show" })
    vim.list_extend(items, model_key_stubs)
    return complete_from(items, arglead)
  end
  local first = prev[1]
  if first == "fixed" then
    local rest = {}
    for i = 2, #prev do
      table.insert(rest, prev[i])
    end
    return complete_positional(rest, arglead)
  end
  if first == "ollama" and pos == 2 then
    return ollama_complete(arglead)
  end
  if model_probes[first] and pos == 2 then
    return models_complete(first, arglead)
  end
  return {}
end

-- Provider label governing a `model=` completion: an explicit provider= in the
-- command line wins, else the active config.
local function kv_model_provider(cmdline)
  local explicit = (cmdline or ""):match("provider=(%S+)")
  if explicit then
    return explicit
  end
  local model = require("master-hand.config").get().model or {}
  if model.provider == "ollama" then
    if model.endpoint and model.endpoint:match("ollama%.com") then
      return "ollama-cloud"
    end
    return "ollama"
  end
  if model_probes[model.provider] then
    return model.provider
  end
  return nil
end

function M.model_complete(arglead, cmdline, _)
  if arglead:find("=", 1, true) then
    local key, val = arglead:match("^([^=]+)=(.*)$")
    local values = key and kv_values[key]
    if key == "model" then
      local provider = kv_model_provider(cmdline)
      if provider == "ollama" then
        values = ollama_complete(val)
      else
        values = provider and models_complete(provider, val) or {}
      end
    end
    if not values then
      return {}
    end
    local out = {}
    for _, v in ipairs(values) do
      if v:find(val, 1, true) == 1 then
        table.insert(out, key .. "=" .. v)
      end
    end
    return out
  end
  return complete_positional(positional_context(arglead, cmdline), arglead)
end

function M.auth_complete(arglead)
  return complete_from(auth_items, arglead)
end

return M
