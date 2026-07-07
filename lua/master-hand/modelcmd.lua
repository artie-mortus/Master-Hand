-- Model and auth command implementation used by :MHModel / :MHAuth.
local config = require("master-hand.config")
local state = require("master-hand.state")
local ui = require("master-hand.ui")
local providers = require("master-hand.providers")
local auth = require("master-hand.auth")

local M = {}

local model_providers = {
  none = true,
  auto = true,
  ollama = true,
  openrouter = true,
  anthropic = true,
  openai = true,
  openai_compatible = true,
  ollama_cloud = true,
  ["ollama-cloud"] = true,
  codex = true,
  claude = true,
  gemini = true,
  pi = true,
  cli = true,
}

local function normalize_provider(provider)
  if provider == "openai" then
    return "openai_compatible"
  end
  if provider == "ollama_cloud" or provider == "ollama-cloud" then
    return "ollama"
  end
  return provider
end

local function is_ollama_cloud(provider)
  return provider == "ollama_cloud" or provider == "ollama-cloud"
end

local function infer_provider(model_name)
  model_name = (model_name or ""):lower()
  if model_name:match("^gpt%-?%d") or model_name:match("^o%d") then
    return "openai_compatible"
  end
  return "ollama"
end

local function apply_model_defaults(update)
  if not update.provider and update.name and update.name ~= vim.NIL then
    update.provider = infer_provider(update.name)
  end
  if not update.provider then
    return update
  end
  local cloud = is_ollama_cloud(update.provider)
  update.provider = normalize_provider(update.provider)
  if cloud then
    update.endpoint = update.endpoint or "https://ollama.com/api/chat"
    update.api_key_env = update.api_key_env or "OLLAMA_API_KEY"
  elseif update.provider == "ollama" then
    update.endpoint = update.endpoint or vim.NIL
    update.api_key_env = update.api_key_env or vim.NIL
  elseif update.provider == "openai_compatible" then
    update.endpoint = update.endpoint or "https://api.openai.com/v1/chat/completions"
    update.api_key_env = update.api_key_env or "OPENAI_API_KEY"
  elseif update.provider == "openrouter" then
    update.endpoint = vim.NIL
    update.api_key_env = update.api_key_env or "OPENROUTER_API_KEY"
  elseif update.provider == "anthropic" then
    update.endpoint = vim.NIL
    update.api_key_env = update.api_key_env or "ANTHROPIC_API_KEY"
  else
    update.endpoint = vim.NIL
    update.api_key_env = vim.NIL
    if auth.is_account_provider(update.provider) then
      update.api_key = vim.NIL
    end
  end
  if
    update.provider == "auto"
    or update.provider == "none"
    or update.provider == "codex"
    or update.provider == "claude"
    or update.provider == "gemini"
    or update.provider == "pi"
  then
    update.name = vim.NIL
  end
  return update
end

local function model_summary()
  local model = config.get().model or {}
  local parts = { "provider=" .. tostring(model.provider or "?") }
  if model.selection and model.selection ~= "" then
    table.insert(parts, "selection=" .. tostring(model.selection))
  end
  if model.ranked and #model.ranked > 0 then
    table.insert(parts, "ranked=" .. tostring(#model.ranked))
  end
  if model.name and model.name ~= "" then
    table.insert(parts, "name=" .. model.name)
  end
  if model.endpoint and model.endpoint ~= "" then
    table.insert(parts, "endpoint=" .. model.endpoint)
  end
  if model.api_key_env and model.api_key_env ~= "" then
    table.insert(parts, "api_key_env=" .. model.api_key_env)
  end
  if model.api_key and model.api_key ~= "" then
    table.insert(parts, "api_key=" .. auth.mask(model.api_key))
  end
  if model.executable and model.executable ~= "" then
    table.insert(parts, "executable=" .. model.executable)
  end
  return table.concat(parts, " ")
end

local function parse_model_args(args)
  args = args or {}
  if #args == 0 then
    return nil
  end
  local update = {}
  local has_kv = false
  for _, arg in ipairs(args) do
    if arg:find("=", 1, true) then
      has_kv = true
    end
  end
  if has_kv then
    for _, arg in ipairs(args) do
      local k, v = arg:match("^([^=]+)=(.*)$")
      if k then
        if k == "model" then
          k = "name"
        end
        update[k] = v ~= "" and v or vim.NIL
      end
    end
    return apply_model_defaults(update)
  end

  local first = args[1]
  if first == "fixed" then
    update.selection = "fixed"
    if #args == 1 then
      return update
    end
    table.remove(args, 1)
    local nested = parse_model_args(args) or {}
    nested.selection = "fixed"
    return nested
  end
  local explicit_provider = model_providers[first]
  update.provider = explicit_provider and first or infer_provider(first)
  update.name = explicit_provider and (args[2] or vim.NIL) or first
  if update.provider == "openai_compatible" and args[2] and args[2]:match("^https?://") then
    update.endpoint = args[2]
    update.name = args[3] or vim.NIL
  elseif explicit_provider and args[3] and args[3]:match("^https?://") then
    update.endpoint = args[3]
  end
  return apply_model_defaults(update)
end

-- Which picker label the current stored provider corresponds to (config normalizes
-- openai->openai_compatible and ollama-cloud->ollama, so disambiguate by endpoint).
local function current_provider_label()
  local m = config.get().model or {}
  if m.provider == "openai_compatible" then
    if m.endpoint and not m.endpoint:match("api%.openai%.com") then
      return "openai_compatible"
    end
    return "openai"
  end
  if m.provider == "ollama" then
    if m.endpoint and m.endpoint:match("ollama%.com") then
      return "ollama-cloud"
    end
    return "ollama"
  end
  return m.provider
end

-- Reuse the CLI parse path so picker choices share defaults with :MHModel args.
local function apply_model(args)
  local update = parse_model_args(args)
  if update then
    config.set_model(update)
    state.set_suggestions({})
    ui.render()
  end
  local summary = model_summary()
  if auth.status(config.get().model):find("auth=missing", 1, true) then
    summary = summary .. " — run :MHAuth " .. tostring(config.get().model.provider)
  end
  vim.notify("Master Hand model: " .. summary)
end

local function notify_current_model()
  vim.notify("Master Hand model: " .. model_summary())
end

local provider_choices = {
  { value = "auto", desc = "auto — pick best available" },
  { value = "none", desc = "none — disable model calls" },
  { value = "ollama", desc = "ollama — local models" },
  { value = "ollama-cloud", desc = "ollama-cloud — Ollama Cloud API" },
  { value = "openai", desc = "openai — OpenAI-compatible API" },
  { value = "anthropic", desc = "anthropic — Anthropic API" },
  { value = "openrouter", desc = "openrouter — OpenRouter API" },
  { value = "openai_compatible", desc = "openai_compatible — custom OpenAI-compatible endpoint" },
  { value = "codex", desc = "codex — Codex CLI account login" },
  { value = "claude", desc = "claude — Claude CLI account login" },
  { value = "gemini", desc = "gemini — Gemini CLI account login" },
  { value = "pi", desc = "pi — Pi read-only background model" },
  { value = "cli", desc = "cli — custom CLI command" },
}

-- Providers whose model name is entered free-form via vim.ui.input.
local input_providers = {
  ["ollama-cloud"] = true,
  openai = true,
  anthropic = true,
  openrouter = true,
  openai_compatible = true,
  cli = true,
}

-- API providers whose available models can be fetched live from the provider's
-- model-list endpoint, so the picker always shows current models.
local listable_providers = {
  ["ollama-cloud"] = true,
  openai = true,
  anthropic = true,
  openrouter = true,
  openai_compatible = true,
}

local function pick_model_name_input(provider)
  local default = current_provider_label() == provider and (config.get().model or {}).name or ""
  vim.ui.input({ prompt = "Model name (empty = default): ", default = default }, function(input)
    -- Empty or cancelled input applies the provider only.
    if not input or input == "" then
      apply_model({ provider })
    else
      apply_model({ provider, input })
    end
  end)
end

-- Model table used only to fetch the provider's model list: reuse the live config
-- when the picker choice matches the active provider (keeps custom endpoints and
-- key envs), otherwise the provider's defaults.
local function probe_model_for(provider)
  if current_provider_label() == provider then
    return vim.deepcopy(config.get().model or {})
  end
  local update = apply_model_defaults({ provider = provider })
  local probe = {}
  for k, v in pairs(update) do
    if v ~= vim.NIL then
      probe[k] = v
    end
  end
  return probe
end

local function format_token_count(n)
  if not n then
    return nil
  end
  if n >= 1000000 then
    return string.format("%gM", n / 1000000)
  end
  if n >= 1000 then
    return string.format("%dK", math.floor(n / 1000))
  end
  return tostring(n)
end

-- One picker line per model: id plus whatever models.dev metadata is present
-- (context window, thinking support, $in/$out per Mtok). Direct-endpoint fallback
-- items carry only the id.
local function model_item_label(item)
  local parts = { item.id }
  local ctx = format_token_count(item.context)
  if ctx then
    table.insert(parts, ctx .. " ctx")
  end
  if item.reasoning then
    table.insert(parts, "think")
  end
  if item.cost_input and item.cost_output then
    table.insert(parts, string.format("$%.4g/$%.4g", item.cost_input, item.cost_output))
  end
  return table.concat(parts, " · ")
end

local function pick_model_from_list(provider)
  vim.notify("Master Hand: fetching " .. provider .. " model list…")
  providers.list_models(probe_model_for(provider), function(items, err)
    if not items or #items == 0 then
      if err then
        vim.notify("Master Hand: could not list " .. provider .. " models (" .. tostring(err) .. "); enter a name", vim.log.levels.WARN)
      end
      pick_model_name_input(provider)
      return
    end
    local ids, label_for = {}, {}
    for _, item in ipairs(items) do
      table.insert(ids, item.id)
      label_for[item.id] = model_item_label(item)
    end
    require("master-hand.complete").set_models_cache(provider, ids)
    local manual = "(type model name manually)"
    local current_name = current_provider_label() == provider and (config.get().model or {}).name or nil
    local choices = { manual }
    vim.list_extend(choices, ids)
    vim.ui.select(choices, {
      prompt = provider .. " model",
      format_item = function(id)
        local label = label_for[id] or id
        if id == current_name then
          return label .. "  (current)"
        end
        return label
      end,
    }, function(choice)
      if not choice then
        notify_current_model()
        return
      end
      if choice == manual then
        pick_model_name_input(provider)
        return
      end
      apply_model({ provider, choice })
    end)
  end)
end

local function pick_ollama_model()
  providers.list_ollama_models(function(names)
    if not names or #names == 0 then
      vim.ui.input({ prompt = "Ollama model name (empty = auto-pick): " }, function(input)
        if not input or input == "" then
          apply_model({ "ollama" })
        else
          apply_model({ "ollama", input })
        end
      end)
      return
    end
    local auto = "(auto-pick best local model)"
    local items = { auto }
    vim.list_extend(items, names)
    vim.ui.select(items, { prompt = "Ollama model" }, function(choice)
      if not choice then
        notify_current_model()
        return
      end
      if choice == auto then
        apply_model({ "ollama" })
      else
        apply_model({ "ollama", choice })
      end
    end)
  end)
end

local function on_provider_chosen(provider)
  if provider == "ollama" then
    pick_ollama_model()
  elseif listable_providers[provider] then
    pick_model_from_list(provider)
  elseif input_providers[provider] then
    pick_model_name_input(provider)
  else
    apply_model({ provider })
  end
end

local function open_model_picker()
  local current = current_provider_label()
  vim.ui.select(provider_choices, {
    prompt = "Master Hand model (" .. model_summary() .. ")",
    format_item = function(item)
      if item.value == current then
        return item.desc .. "  (current)"
      end
      return item.desc
    end,
  }, function(choice)
    if not choice then
      notify_current_model()
      return
    end
    on_provider_chosen(choice.value)
  end)
end

function M.model(args)
  args = args or {}
  if #args == 0 then
    open_model_picker()
    return
  end
  if args[1] == "show" then
    notify_current_model()
    return
  end
  apply_model(args)
end

local function current_model_with(update)
  return vim.tbl_deep_extend("force", config.get().model or {}, update or {})
end

local function auth_env_for(update)
  local env = update.api_key_env or auth.default_env(current_model_with(update))
  return env or "MASTER_HAND_API_KEY"
end

local function run_login_background(argv)
  local ok, err = pcall(vim.system, argv, { text = true, timeout = 600000 }, function(res)
    vim.schedule(function()
      local output = vim.trim((res.stdout or "") .. (res.stderr or ""))
      if res.code == 0 then
        vim.notify("Master Hand auth login complete" .. (output ~= "" and (": " .. output) or ""))
      else
        vim.notify(
          "Master Hand auth login failed" .. (output ~= "" and (": " .. output) or (" (exit " .. tostring(res.code) .. ")")),
          vim.log.levels.ERROR
        )
      end
    end)
  end)
  if not ok then
    vim.notify("Master Hand auth login failed: " .. tostring(err), vim.log.levels.ERROR)
  end
end

function M.auth(args)
  args = vim.deepcopy(args or {})
  if #args == 0 then
    vim.notify("Master Hand auth: " .. auth.status(config.get().model))
    return
  end

  if args[1] == "clear" then
    local env = auth.default_env(config.get().model)
    if env then
      vim.env[env] = nil
    end
    config.set_model({ api_key = vim.NIL, api_key_env = vim.NIL })
    vim.notify("Master Hand auth cleared: " .. auth.status(config.get().model))
    return
  end

  local update = {}
  if model_providers[args[1]] and args[1] ~= "auto" and args[1] ~= "none" then
    update = apply_model_defaults({ provider = args[1] })
    table.remove(args, 1)
  end

  local value = args[1]
  if value == "login" then
    config.set_model(update)
    local argv, login_err = auth.login_command(config.get().model)
    if not argv then
      vim.notify("Master Hand auth login failed: " .. tostring(login_err), vim.log.levels.ERROR)
      return
    end
    run_login_background(argv)
    vim.notify(
      "Master Hand auth login started in background for "
        .. tostring(config.get().model.provider)
        .. "; browser may open if provider requires it"
    )
    return
  end
  if auth.is_account_provider(current_model_with(update).provider) then
    config.set_model(update)
    if not value or value == "" or value == "status" then
      vim.notify(
        "Master Hand auth: "
          .. auth.status(config.get().model)
          .. " (run :MHAuth "
          .. tostring(config.get().model.provider)
          .. " login if needed)"
      )
    else
      vim.notify(
        "Master Hand auth: "
          .. tostring(config.get().model.provider)
          .. " uses account login, not API keys. Run :MHAuth "
          .. tostring(config.get().model.provider)
          .. " login",
        vim.log.levels.WARN
      )
    end
    return
  end
  if value and value:match("^env:") then
    update.api_key_env = value:sub(5)
    update.api_key = vim.NIL
    config.set_model(update)
    vim.notify("Master Hand auth: " .. auth.status(config.get().model))
    return
  end

  if not value or value == "" then
    value = vim.fn.inputsecret("Master Hand API key: ")
  end
  if not value or value == "" then
    vim.notify("Master Hand auth unchanged", vim.log.levels.WARN)
    return
  end

  local env = auth_env_for(update)
  vim.env[env] = value
  update.api_key_env = env
  update.api_key = vim.NIL
  config.set_model(update)
  vim.notify("Master Hand auth: " .. auth.status(config.get().model))
end

function M.model_status()
  local content, err = providers.complete({ { role = "user", content = "Return exactly: ok" } }, { max_tokens = 8 })
  if content then
    vim.notify("Master Hand model connected: " .. tostring(content):gsub("%s+", " "))
  else
    vim.notify("Master Hand model failed: " .. tostring(err), vim.log.levels.ERROR)
  end
end

return M
