-- Headless smoke/unit tests for core safety and repo-context behavior.
vim.opt.rtp:append(vim.fn.getcwd())
local config = require("master-hand.config")
local path = require("master-hand.path")
local schema = require("master-hand.schema")
local runner = require("master-hand.runner")
local providers = require("master-hand.providers")
local auth = require("master-hand.auth")
local agent = require("master-hand.agent")
local actions = require("master-hand.actions")
local state = require("master-hand.state")
local storage = require("master-hand.storage")
local ui = require("master-hand.ui")
local search = require("master-hand.search")
local index = require("master-hand.index")
local git = require("master-hand.git")
local health = require("master-hand.health")
local testcmd = require("master-hand.testcmd")

local function assert_eq(a, b, msg)
  assert(vim.deep_equal(a, b), (msg or "assert_eq") .. ": " .. vim.inspect(a) .. " ~= " .. vim.inspect(b))
end

config.setup({ storage = { enabled = false } })
assert_eq(type(health.check), "function", "health module exports check")
local health_ok, health_err = pcall(vim.cmd, "checkhealth master-hand")
assert(health_ok, ":checkhealth master-hand does not error: " .. tostring(health_err))
-- Zero-config provider detection: deterministic via seams, real env restored after.
do
  local detect = require("master-hand.detect")
  assert_eq(config.defaults.model.provider, "detect", "zero-config default resolves a provider at setup")
  local orig_is_executable, orig_getenv = detect.is_executable, detect.getenv
  detect.is_executable = function(bin)
    return bin == "pi"
  end
  detect.getenv = function()
    return nil
  end
  config.setup({ storage = { enabled = false } })
  assert_eq(config.get().model.provider, "pi", "pi CLI detected first")
  assert(config.get().model.detected:match("pi"), "detection labels its source")
  detect.is_executable = function()
    return false
  end
  detect.getenv = function(name)
    return name == "ANTHROPIC_API_KEY" and "sk-test" or nil
  end
  config.setup({ storage = { enabled = false } })
  assert_eq(config.get().model.provider, "anthropic", "env key detected when no CLI present")
  assert_eq(config.get().model.name, "claude-sonnet-4-5", "env detection fills a default model name")
  detect.getenv = function()
    return nil
  end
  config.setup({ storage = { enabled = false } })
  assert_eq(config.get().model.provider, "none", "nothing detected degrades to heuristics-only")
  config.setup({ storage = { enabled = false }, model = { provider = "pi" } })
  assert_eq(config.get().model.detected, nil, "explicit provider skips detection")
  assert_eq(config.get().model.fallback.provider, "ollama-cloud", "Pi fallback defaults to Ollama Cloud")
  assert_eq(config.get().model.fallback.name, nil, "Ollama Cloud fallback requires a user-selected model")
  assert_eq(config.get().model.timeout_ms, 60000, "model timeout allows cold local models")
  detect.is_executable, detect.getenv = orig_is_executable, orig_getenv
end
config.setup({ storage = { enabled = false } })
assert_eq(config.get().agent.enabled, true, "agent handoff enabled by default after approval")
assert(path.is_ignored("node_modules/x.js", config.get().ignore), "node_modules ignored")
assert(path.is_ignored(".env.local", config.get().ignore), ".env.* ignored")
assert(not path.is_ignored("lua/x.lua", config.get().ignore), "lua file not ignored")
assert(path.is_ignored("src/build/x.js", { "build/" }), "ignored dirs match path segment boundaries")
assert(not path.is_ignored("rebuild/x.js", { "build/" }), "ignored dirs do not match inside larger path segments")
config.setup({ storage = { enabled = false }, commands = { allowlist = { "git" } }, ignore = { "secrets/" } })
assert_eq(config.get().commands.allowlist, { "git" }, "command allowlist setup replaces default list")
assert_eq(config.get().ignore, { "secrets/" }, "ignore setup replaces default list")
config.setup({ storage = { enabled = false } })
assert(#search.goal_terms("Add configurable keybindings to plugin") >= 2, "goal terms extracted")
local idx = index.build(vim.fn.getcwd())
assert(idx.files_seen > 0, "index sees repo files")
assert(idx.languages.Lua and idx.languages.Lua > 0, "index detects Lua files")
assert(#idx.entrypoints > 0, "index detects entrypoints")

config.setup({ storage = { enabled = true } })
local root_a, root_b = "/tmp/fake-root-a", "/tmp/fake-root-b"
local encoded_a, encoded_b = storage.state_file(root_a), storage.state_file(root_b)
assert(encoded_a ~= encoded_b, "storage maps different roots to different files")
local original_storage_state_file = storage.state_file
local storage_dir = vim.fn.tempname()
vim.fn.mkdir(storage_dir, "p")
storage.state_file = function(root)
  if root == nil or root == "" then
    return storage_dir .. "/state.json"
  end
  return storage_dir .. "/" .. root:gsub("[^%w%-_]", "_") .. ".json"
end
local file_a, file_b = storage.state_file(root_a), storage.state_file(root_b)
assert(file_a ~= file_b, "storage maps different roots to different files")
storage.save({ x = 1 }, root_a)
assert_eq(storage.load(root_a).x, 1, "storage saves and loads per-project state")
if vim.fn.filereadable(storage.state_file()) ~= 1 then
  assert(storage.load(root_b).x ~= 1, "storage does not leak state across project roots")
end
storage.state_file = original_storage_state_file
vim.fn.delete(storage_dir, "rf")
config.setup({ storage = { enabled = false } })

local tmp_repo = vim.fn.tempname()
vim.fn.mkdir(tmp_repo, "p")
local function git_ok(args)
  local res = vim.system(args, { cwd = tmp_repo, text = true }):wait()
  assert(res.code == 0, table.concat(args, " ") .. ": " .. (res.stderr or res.stdout or "failed"))
end
git_ok({ "git", "init" })
git_ok({ "git", "config", "user.email", "master-hand@example.invalid" })
git_ok({ "git", "config", "user.name", "Master Hand Test" })
vim.fn.writefile({ "return 1" }, tmp_repo .. '/quoted "old".lua')
git_ok({ "git", "add", "." })
git_ok({ "git", "commit", "-m", "init" })
git_ok({ "git", "mv", 'quoted "old".lua', 'quoted "new".lua' })
local changed = git.changed_files(tmp_repo)
assert_eq(#changed, 1, "git status parser handles quoted rename")
assert_eq(changed[1].file, 'quoted "new".lua', "git status parser returns renamed target")

vim.fn.writefile({ "SECRET_TOKEN=hunter2" }, tmp_repo .. "/.env")
vim.fn.writefile({ "return 2" }, tmp_repo .. "/ok.lua")
git_ok({ "git", "add", "-f", ".env", "ok.lua" })
local staged_diff_done, staged_diff_out = false, nil
git.staged_diff_async(tmp_repo, nil, function(out)
  staged_diff_out = out
  staged_diff_done = true
end)
vim.wait(5000, function()
  return staged_diff_done
end)
assert(staged_diff_done, "staged_diff_async calls back")
assert(staged_diff_out:match("ok%.lua"), "staged diff includes normal staged files")
assert(not staged_diff_out:match("hunter2"), "staged diff excludes ignored .env content")
vim.fn.delete(tmp_repo, "rf")

local s = schema.suggestion({ title = "Do thing", confidence = 9, action_type = "command" })
assert_eq(s.confidence, 1)
assert_eq(s.requires_approval, true)
s = schema.suggestion({ title = "Run thing", action_type = "command", requires_approval = false })
assert_eq(s.requires_approval, true, "untrusted command suggestions still require approval")

state.data.pending_actions = {}
local action = actions.create({ type = "command", title = "Run safe command", argv = { "git", "status" } })
assert_eq(#actions.list(), 1)
actions.approve(action.id)
assert_eq(actions.get(action.id), nil, "approved actions stop being pending")
assert_eq(#actions.list(), 0)
state.set_suggestions({ schema.suggestion({ title = "Multiline", reason = "line one\nline two", next_action = "retry\nnow" }) })
ui.render()
config.setup({ storage = { enabled = false }, ui = { highlights = { MasterHandTitle = { fg = "#123456", bold = true } } } })
ui.render()
local title_hl = vim.api.nvim_get_hl(0, { name = "MasterHandTitle", link = false })
assert_eq(title_hl.fg, tonumber("123456", 16), "sidebar highlight fg configurable")
assert_eq(title_hl.bold, true, "sidebar highlight style configurable")
local old_columns = vim.o.columns
vim.o.columns = 120
config.setup({ storage = { enabled = false }, ui = { width = 46, max_width_ratio = 0.45 } })
ui.open()
assert_eq(vim.api.nvim_win_get_width(ui.win), 46, "sidebar uses configured width when room exists")
assert_eq(vim.wo[ui.win].winfixwidth, true, "sidebar keeps fixed width across terminal resize")
vim.o.columns = 80
ui.apply_width()
assert_eq(vim.api.nvim_win_get_width(ui.win), 36, "sidebar clamps to max screen ratio")
vim.o.columns = 120
ui.apply_width()
vim.api.nvim_win_set_width(ui.win, 60)
ui.note_resized({ ui.win })
assert_eq(ui.user_width, 60, "manual resize recorded as user width")
ui.apply_width()
assert_eq(vim.api.nvim_win_get_width(ui.win), 54, "user width still clamped to max ratio")
ui.note_resized({ ui.win })
assert_eq(ui.user_width, 60, "programmatic clamp does not overwrite user width")
vim.api.nvim_win_set_width(ui.win, 30)
ui.note_resized({ ui.win })
ui.apply_width()
assert_eq(vim.api.nvim_win_get_width(ui.win), 30, "manual width survives refresh")
ui.user_width = nil
ui.apply_width()
assert_eq(vim.api.nvim_win_get_width(ui.win), 46, "clearing user width restores configured width")
state.set_suggestions({
  schema.suggestion({
    title = "Preview me",
    reason = "This reason should render from cached state only.",
    files = { "lua/master-hand/ui.lua" },
    next_action = "inspect float",
  }),
})
ui.render()
local sidebar_lines = vim.api.nvim_buf_get_lines(ui.buf, 0, -1, false)
for i, line in ipairs(sidebar_lines) do
  if line:match("^1%.") then
    vim.api.nvim_win_set_cursor(ui.win, { i, 0 })
    break
  end
end
local preview_ok, preview_err = pcall(ui.preview_selected)
assert(preview_ok, "preview_selected does not throw: " .. tostring(preview_err))
assert(ui.preview_win and vim.api.nvim_win_is_valid(ui.preview_win), "preview_selected opens a floating preview")
ui.preview_selected()
assert(not (ui.preview_win and vim.api.nvim_win_is_valid(ui.preview_win)), "second preview_selected closes the preview")
state.set_suggestions({
  schema.suggestion({ id = "nav-one", title = "Nav one", reason = "first", files = { "lua/master-hand/ui.lua" }, next_action = "a" }),
  schema.suggestion({ id = "nav-two", title = "Nav two", reason = "second", next_action = "b" }),
})
ui.render()
assert_eq(#ui.suggestion_ranges, 2, "render records a line range per suggestion")
vim.api.nvim_win_set_cursor(ui.win, { 1, 0 })
assert_eq(ui.suggestion_under_cursor(), nil, "header lines select no suggestion")
ui.select_next()
assert_eq(ui.suggestion_under_cursor().id, "nav-one", "select_next jumps to the first suggestion")
ui.update_selection()
assert(#vim.api.nvim_buf_get_extmarks(ui.buf, ui.ns_sel, 0, -1, {}) > 0, "selected suggestion block is highlighted")
ui.select_next()
assert_eq(ui.suggestion_under_cursor().id, "nav-two", "select_next advances to the next suggestion")
ui.select_next()
assert_eq(ui.suggestion_under_cursor().id, "nav-one", "select_next wraps to the first suggestion")
ui.select_prev()
assert_eq(ui.suggestion_under_cursor().id, "nav-two", "select_prev wraps back to the last suggestion")
local layout = table.concat(vim.api.nvim_buf_get_lines(ui.buf, 0, -1, false), "\n")
assert(layout:match("Steering"), "sidebar always shows Steering section")
assert(layout:match("  next: "), "sidebar shows short-term goal")
assert(layout:match("  direction: "), "sidebar shows long-term goal")
assert(layout:match("model status:"), "sidebar shows model/auth status")
state.data.last_model_error = "boom"
ui.render()
layout = table.concat(vim.api.nvim_buf_get_lines(ui.buf, 0, -1, false), "\n")
assert(layout:match("model last error: boom"), "sidebar shows last model error")
assert(layout:match("Next move: :MHModelStatus"), "sidebar model errors include a recovery action")
state.data.last_model_error = nil
state.data._guidance_test_saved = {
  context = state.data.last_context,
  suggestions = state.data.suggestions,
  capabilities = state.data.capabilities,
}
state.data.capabilities = { git = true, git_repo = true, rg = true }
config.setup({ storage = { enabled = false }, model = { provider = "none" } })
assert(ui.guidance():match(":MHModel"), "disabled model guidance opens model picker")
config.setup({
  storage = { enabled = false },
  model = { provider = "openrouter", name = "test", api_key_env = "MASTER_HAND_GUIDANCE_MISSING" },
})
assert(ui.guidance():match(":MHAuth openrouter"), "missing auth guidance names the provider")
config.setup({ storage = { enabled = false }, model = { provider = "auto" } })
state.data.last_context = {}
state.data.capabilities.git = false
assert(ui.guidance():match("install Git"), "missing git guidance explains how to restore context")
state.data.capabilities = { git = true, git_repo = false, rg = true }
assert(ui.guidance():match("open Neovim inside a Git repository"), "non-repo guidance explains how to restore git context")
state.data.capabilities = { git = true, git_repo = true, rg = false }
assert(ui.guidance():match("install ripgrep"), "missing ripgrep guidance explains reduced search context")
state.data.capabilities.rg = true
state.data.last_context = nil
assert(ui.guidance():match(":MHSuggest"), "missing context guidance offers refresh")
state.data.last_context = {}
state.set_suggestions({})
assert(ui.guidance():match(":MHGoal"), "empty suggestions guidance offers refresh and steering")
state.data.last_context = state.data._guidance_test_saved.context
state.data.suggestions = state.data._guidance_test_saved.suggestions
state.data.capabilities = state.data._guidance_test_saved.capabilities
state.data._guidance_test_saved = nil
assert(not layout:match("Pending approvals"), "empty pending approvals section hidden")
assert(not layout:match("root:"), "sidebar summary drops root path")
assert(not layout:match("buffers="), "sidebar summary drops buffer counts")
ui.close()
vim.o.columns = old_columns
config.setup({ storage = { enabled = false } })

local diff_check = require("master-hand.diff")
local applied, apply_err = diff_check.apply(vim.fn.getcwd(), 'diff --git "a/x y" "b/x y"\n--- "a/x y"\n+++ "b/x y"\n')
assert(not applied and apply_err:match("quoted paths blocked"), "quoted diff paths rejected")
applied, apply_err = diff_check.apply(vim.fn.getcwd(), "diff --git a/ok.lua b/ok.lua\n--- a/.env.local\n+++ b/.env.local\n")
assert(not applied and apply_err:match("unsafe path: %.env%.local"), "ignored paths with tab-less headers still caught")
config.setup({ storage = { enabled = false }, ignore = { "secrets/" } })
applied, apply_err = diff_check.apply(vim.fn.getcwd(), "diff --git a/.git/config b/.git/config\n--- a/.git/config\n+++ b/.git/config\n")
assert(not applied and apply_err:match("unsafe path: %.git/config"), ".git paths stay blocked even when ignore is replaced")
config.setup({ storage = { enabled = false } })

local tmux_argv = agent.argv({ adapter = "tmux", target = "sess:1.2" }, "line one\nline two", "/tmp/repo")
assert_eq(tmux_argv[5], "-l", "tmux send-keys sends prompt literally")
assert(tmux_argv[6] == "line one line two", "tmux prompt collapsed to one line")
assert(vim.tbl_contains(tmux_argv, "C-m"), "tmux sends Enter as separate key")
local bad_agent_argv, bad_agent_err = agent.argv({ command = "fake-agent --task {prompt}" }, "hello", "/tmp/repo")
assert(not bad_agent_argv and bad_agent_err:match("argv table"), "agent command strings rejected")
local dollar_argv = agent.argv({ command = { "zellij", "run", "--cwd", "{root}", "--", "pi", "$" } }, "do the thing", "/tmp/repo")
assert_eq(dollar_argv[#dollar_argv], "do the thing", "$ argv element expands to the prompt")
assert_eq(dollar_argv[4], "/tmp/repo", "{root} still expands alongside $")
local literal_argv = agent.argv({ command = { "run", "--env", "A=$B", "$" } }, "p", "/tmp/repo")
assert_eq(literal_argv[3], "A=$B", "embedded $ stays literal; only whole-element $ expands")

local ok, err = runner.validate({ "rm", "-rf", "." })
assert(not ok and err:match("blocked"), "rm blocked")
ok, err = runner.validate({ "git", "clean", "-fd" })
assert(not ok and err:match("blocked"), "git clean blocked")
ok, err = runner.validate({ "git", "reset", "--hard" })
assert(not ok and err:match("blocked"), "git reset blocked")
ok, err = runner.validate({ "git", "-C", ".", "clean", "-fd" })
assert(not ok and err:match("blocked"), "git -C clean blocked")
ok, err = runner.validate({ "git", "-C", ".", "reset", "--hard" })
assert(not ok and err:match("blocked"), "git -C reset blocked")
ok, err = runner.validate({ "git", "status" })
assert(ok and ok[1] == "git", "git status allowed")
ok, err = runner.validate({ "npm", "run", "format" })
assert(ok and ok[1] == "npm", "safe command with blocklist substring allowed")
ok, err = runner.validate("git status")
assert(not ok and err:match("argv/list"), "shell strings rejected")

local original_system = vim.system
vim.system = function()
  return {
    wait = function()
      return { code = 1, signal = 0, stdout = "", stderr = "boom" }
    end,
  }
end
local ran, rerr = runner.run(vim.fn.getcwd(), { "git", "status" })
assert(not ran and rerr:match("exit 1: boom"), "failed approved commands return an error")
vim.system = function()
  return {
    wait = function()
      return { code = 124, signal = 15, stdout = "", stderr = "" }
    end,
  }
end
local content, perr = providers.complete(
  {},
  { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x", timeout_ms = 1234 }
)
assert(not content and perr:match("timed out after 1%.2s"), "provider timeout includes actionable error")
vim.system = function()
  return {
    wait = function()
      return { code = 0, signal = 0, stdout = '{"choices":[{"message":{"content":"[]"}}]}', stderr = "" }
    end,
  }
end
content, perr = providers.complete({}, { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x" })
assert_eq(content, "[]", "provider returns content")
assert_eq(perr, nil, "successful provider call has nil error")
vim.system = function()
  return {
    wait = function()
      return { code = 0, signal = 0, stdout = "null", stderr = "" }
    end,
  }
end
content, perr = providers.complete({}, { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x" })
assert(not content and perr:match("unexpected JSON type"), "JSON null response returns error instead of crashing")
local secret_call = nil
vim.system = function(argv_arg, opts_arg)
  secret_call = { argv = argv_arg, opts = opts_arg }
  return {
    wait = function()
      return { code = 0, signal = 0, stdout = '{"choices":[{"message":{"content":"ok"}}]}', stderr = "" }
    end,
  }
end
vim.env.MASTER_HAND_TEST_SECRET_KEY = "sk-super-secret"
content, perr = providers.complete(
  {},
  { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x", api_key_env = "MASTER_HAND_TEST_SECRET_KEY" }
)
assert_eq(content, "ok", "provider call with key succeeds")
assert(not table.concat(secret_call.argv, " "):match("sk%-super%-secret"), "api key never appears in process argv")
assert(secret_call.opts.stdin and secret_call.opts.stdin:match("sk%-super%-secret"), "api key passes via curl config on stdin")
vim.env.MASTER_HAND_TEST_SECRET_KEY = nil

-- Request body must ride stdin, not argv: single exec args cap at ~128KiB (E2BIG).
local big_call = nil
vim.system = function(argv_arg, opts_arg)
  big_call = { argv = argv_arg, opts = opts_arg }
  return {
    wait = function()
      return { code = 0, signal = 0, stdout = '{"choices":[{"message":{"content":"ok"}}]}', stderr = "" }
    end,
  }
end
local big_message = string.rep("x", 300000)
content, perr = providers.complete(
  { { role = "user", content = big_message } },
  { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x" }
)
assert_eq(content, "ok", "provider call with large body succeeds")
for _, arg in ipairs(big_call.argv) do
  assert(#arg < 4096, "no argv element carries the request body: " .. #arg .. " bytes")
end
assert(big_call.opts.stdin and #big_call.opts.stdin > 300000, "request body passes via curl config on stdin")

-- curl config quotes stdin values; unescape data-raw to recover the JSON body.
local function stdin_body(opts_arg)
  local raw = (opts_arg and opts_arg.stdin or ""):match('data%-raw = "(.*)"')
  return raw and raw:gsub("\\(.)", "%1") or ""
end
local routed_calls = {}
vim.system = function(argv_arg, opts_arg)
  table.insert(routed_calls, table.concat(argv_arg, " ") .. " " .. stdin_body(opts_arg))
  local body = stdin_body(opts_arg)
  local stdout
  if body:match("model candidate") then
    stdout = '{"choices":[{"message":{"content":"1"}}]}'
  else
    stdout = body:match('"model":"cloud"') and '{"choices":[{"message":{"content":"cloud ok"}}]}' or '{"message":{"content":"local ok"}}'
  end
  return {
    wait = function()
      return { code = 0, signal = 0, stdout = stdout, stderr = "" }
    end,
  }
end
content, perr = providers.complete({}, {
  selection = "auto",
  cloud_policy = "fallback",
  ranked = {
    { provider = "openai", name = "cloud", rank = 99 },
    { provider = "ollama", name = "local", rank = 10, is_local = true },
  },
})
assert_eq(content, "local ok", "cloud-ranked routing can choose local model")
assert(routed_calls[1]:match('"model":"cloud"') and routed_calls[1]:match("model candidate"), "cloud model ranks candidates first")
assert(routed_calls[2]:match('"model":"local"'), "ranker-selected local model runs after cloud ranking")
routed_calls = {}
content, perr = providers.complete({}, {
  selection = "auto",
  cloud_policy = "best",
  ranked = {
    { provider = "openai", name = "cloud", rank = 99 },
    { provider = "ollama", name = "local", rank = 10, is_local = true },
  },
})
assert_eq(content, "cloud ok", "cloud-ranked routing can choose cloud model")
assert(
  routed_calls[1]:match('"model":"cloud"') and routed_calls[1]:match("model candidate"),
  "cloud model ranks best-policy candidates first"
)
assert(routed_calls[2]:match('"model":"cloud"'), "ranker-selected cloud model runs after ranking")
routed_calls = {}
content, perr = providers.complete(
  {},
  { selection = "fixed", provider = "ollama", name = "local", ranked = {
    { provider = "openai", name = "cloud", rank = 99 },
  } }
)
assert_eq(content, "local ok", "fixed selection bypasses ranked routing")
assert_eq(#routed_calls, 1, "fixed selection skips cloud ranking")
local cli_call = nil
vim.system = function(argv_arg, opts_arg)
  cli_call = { argv = argv_arg, opts = opts_arg }
  return {
    wait = function()
      return { code = 0, signal = 0, stdout = "cli ok\n", stderr = "" }
    end,
  }
end
content, perr = providers.complete({ { role = "user", content = "hi" } }, { provider = "claude" })
assert_eq(content, "cli ok", "subscription cli provider returns stdout")
assert_eq(cli_call.argv[1], "claude", "subscription cli provider uses provider executable")
assert(cli_call.argv[#cli_call.argv]:match("user:\nhi"), "subscription cli provider sends prompt without API")
assert_eq(perr, nil, "successful cli provider call has nil error")
content, perr = providers.complete({ { role = "user", content = "hi" } }, { provider = "pi" })
assert_eq(content, "cli ok", "Pi model provider returns stdout")
assert_eq(cli_call.argv[1], "pi", "Pi model provider uses pi executable")
assert(vim.tbl_contains(cli_call.argv, "--no-tools"), "Pi model provider disables tools")
assert(vim.tbl_contains(cli_call.argv, "--no-session"), "Pi model provider is ephemeral")
assert_eq(perr, nil, "successful Pi provider call has nil error")
vim.system = original_system

-- parse_model_ids handles both {data={{id=...}}} and ollama-tags {models={{name=...}}} shapes
assert_eq(
  providers.parse_model_ids({ data = { { id = "claude-a" }, { id = "claude-b" } } })[2],
  "claude-b",
  "parse_model_ids reads data[].id"
)
assert_eq(providers.parse_model_ids({ models = { { name = "gpt-oss:120b" } } })[1], "gpt-oss:120b", "parse_model_ids reads models[].name")
assert_eq(providers.parse_model_ids({ data = {} }), nil, "parse_model_ids returns nil for empty list")
assert_eq(providers.parse_model_ids("nope"), nil, "parse_model_ids returns nil for junk")

-- parse_models_dev maps catalog entries to metadata items, newest release first
local dev_catalog = {
  anthropic = {
    models = {
      ["claude-x"] = {
        id = "claude-x",
        reasoning = true,
        limit = { context = 1000000, output = 128000 },
        cost = { input = 5, output = 25 },
        release_date = "2026-01-01",
      },
      ["claude-y"] = { release_date = "2025-01-01" },
    },
  },
}
local dev_items = providers.parse_models_dev(dev_catalog, "anthropic")
assert_eq(dev_items[1].id, "claude-x", "parse_models_dev sorts newest release first")
assert_eq(dev_items[1].context, 1000000, "parse_models_dev maps context window")
assert_eq(dev_items[1].cost_output, 25, "parse_models_dev maps output cost")
assert(dev_items[1].reasoning, "parse_models_dev maps reasoning flag")
assert_eq(dev_items[2].id, "claude-y", "parse_models_dev keys missing an id fall back to the map key")
assert_eq(providers.parse_models_dev(dev_catalog, "nope"), nil, "parse_models_dev returns nil for unknown provider")

-- list_models: models.dev catalog is the primary source (keyless), stubbed here
local models_dev_cache_file = vim.fn.tempname() .. "-models-dev.json"
providers.models_dev_cache_file = models_dev_cache_file
providers._reset_models_dev_cache()
local list_cmds = {}
vim.system = function(argv_arg, opts_arg, cb_arg)
  table.insert(list_cmds, { argv = argv_arg, opts = opts_arg })
  cb_arg({ code = 0, signal = 0, stdout = vim.json.encode(dev_catalog), stderr = "" })
  return { pid = 789 }
end
local listed_items, listed_err
providers.list_models({ provider = "anthropic" }, function(items, lerr)
  listed_items, listed_err = items or false, lerr
end)
vim.wait(2000, function()
  return listed_items ~= nil
end)
assert_eq(listed_items[1].id, "claude-x", "list_models serves models.dev metadata items without an api key")
assert_eq(listed_err, nil, "successful models.dev list has nil error")
assert(vim.tbl_contains(list_cmds[1].argv, "https://models.dev/api.json"), "list_models fetches the models.dev catalog")
assert(not vim.tbl_contains(list_cmds[1].argv, "-X"), "models.dev fetch uses GET")

-- second provider reuses the cached catalog: no extra fetch
listed_items = nil
providers.list_models({ provider = "openai_compatible" }, function(items, lerr)
  listed_items, listed_err = items or false, lerr
end)
vim.wait(2000, function()
  return listed_items ~= nil
end)
assert(
  listed_items == false and #list_cmds == 2,
  "uncovered models.dev provider falls back to the direct endpoint without refetching the catalog"
)
vim.system = original_system

-- successful fetch persists the catalog to disk
local cache_wrapper = vim.json.decode(table.concat(vim.fn.readfile(models_dev_cache_file), "\n"))
assert(
  type(cache_wrapper.catalog.anthropic) == "table" and tonumber(cache_wrapper.fetched_at),
  "models.dev catalog is cached to disk with a timestamp"
)

-- offline with a fresh disk cache: served from disk, no network attempt at all
providers._reset_models_dev_cache()
list_cmds = {}
vim.system = function(argv_arg, opts_arg, cb_arg)
  table.insert(list_cmds, { argv = argv_arg })
  cb_arg({ code = 6, signal = 0, stdout = "", stderr = "could not resolve host" })
  return { pid = 792 }
end
listed_items, listed_err = nil, nil
providers.list_models({ provider = "anthropic" }, function(items, lerr)
  listed_items, listed_err = items or false, lerr
end)
vim.wait(2000, function()
  return listed_items ~= nil
end)
assert_eq(listed_items[1].id, "claude-x", "fresh disk cache serves the catalog offline")
assert_eq(#list_cmds, 0, "fresh disk cache skips the network entirely")
vim.system = original_system

-- offline with a stale disk cache: fetch attempted, stale copy served on failure
vim.fn.writefile({ vim.json.encode({ fetched_at = os.time() - 2 * 24 * 60 * 60, catalog = dev_catalog }) }, models_dev_cache_file)
providers._reset_models_dev_cache()
list_cmds = {}
vim.system = function(argv_arg, opts_arg, cb_arg)
  table.insert(list_cmds, { argv = argv_arg })
  cb_arg({ code = 6, signal = 0, stdout = "", stderr = "could not resolve host" })
  return { pid = 793 }
end
listed_items, listed_err = nil, nil
providers.list_models({ provider = "anthropic" }, function(items, lerr)
  listed_items, listed_err = items or false, lerr
end)
vim.wait(2000, function()
  return listed_items ~= nil
end)
assert_eq(listed_items[1].id, "claude-x", "stale disk cache serves the catalog when the fetch fails")
assert_eq(listed_err, nil, "stale-cache fallback is not an error")
assert_eq(#list_cmds, 1, "stale disk cache still attempts a refresh first")
vim.system = original_system

-- models.dev unreachable and no disk cache: anthropic falls back to its own endpoint (key required)
vim.fn.delete(models_dev_cache_file)
providers._reset_models_dev_cache()
list_cmds = {}
vim.system = function(argv_arg, opts_arg, cb_arg)
  table.insert(list_cmds, { argv = argv_arg, opts = opts_arg })
  if #list_cmds == 1 then
    cb_arg({ code = 6, signal = 0, stdout = "", stderr = "could not resolve host" })
  else
    cb_arg({ code = 0, signal = 0, stdout = '{"data":[{"id":"claude-z"}]}', stderr = "" })
  end
  return { pid = 790 }
end
listed_items, listed_err = nil, nil
providers.list_models({ provider = "anthropic", api_key = "sekrit" }, function(items, lerr)
  listed_items, listed_err = items or false, lerr
end)
vim.wait(2000, function()
  return listed_items ~= nil
end)
assert_eq(listed_items[1].id, "claude-z", "direct endpoint fallback returns ids when models.dev is unreachable")
assert(vim.tbl_contains(list_cmds[2].argv, "https://api.anthropic.com/v1/models?limit=1000"), "fallback hits the provider model endpoint")
assert(list_cmds[2].opts.stdin:match("x%-api%-key: sekrit"), "fallback sends key via stdin config, not argv")
vim.system = original_system

providers._reset_models_dev_cache()
vim.system = function(argv_arg, opts_arg, cb_arg)
  cb_arg({ code = 6, signal = 0, stdout = "", stderr = "could not resolve host" })
  return { pid = 791 }
end
listed_items, listed_err = nil, nil
providers.list_models({ provider = "anthropic", api_key_env = "MASTER_HAND_TEST_MISSING_KEY" }, function(items, lerr)
  listed_items, listed_err = items or false, lerr
end)
vim.wait(2000, function()
  return listed_items ~= nil
end)
assert(listed_items == false and listed_err:match("api key missing"), "fallback without models.dev still requires the provider key")
vim.system = original_system
providers._reset_models_dev_cache()

listed_items, listed_err = nil, nil
providers.list_models({ provider = "codex" }, function(items, lerr)
  listed_items, listed_err = items or false, lerr
end)
vim.wait(2000, function()
  return listed_items ~= nil
end)
assert(listed_items == false and listed_err:match("not supported"), "list_models rejects unsupported providers")
vim.fn.delete(models_dev_cache_file)
providers.models_dev_cache_file = nil
providers._reset_models_dev_cache()

content, perr = providers.complete({}, { provider = "anthropic", name = "claude-sonnet-4-5", api_key_env = "MASTER_HAND_TEST_MISSING_KEY" })
assert(not content and perr:match("api key missing"), "anthropic requires api key")
content, perr = providers.complete(
  {},
  { provider = "openrouter", name = "anthropic/claude-sonnet-4.5", api_key_env = "MASTER_HAND_TEST_MISSING_KEY" }
)
assert(not content and perr:match("openrouter api key missing"), "openrouter requires api key")
vim.env.MASTER_HAND_TEST_OPENROUTER_KEY = "mh-secret"
assert_eq(
  auth.key({ provider = "openrouter", api_key_env = "MASTER_HAND_TEST_OPENROUTER_KEY" }),
  "mh-secret",
  "auth reads provider key env"
)
assert(
  auth.status({ provider = "openrouter", api_key_env = "MASTER_HAND_TEST_OPENROUTER_KEY" }):match("auth=set"),
  "auth status reports configured key"
)
vim.env.MASTER_HAND_TEST_OPENROUTER_KEY = nil
content, perr = providers.complete({}, { provider = "none" })
assert(not content and perr:match("disabled"), "provider none disables model calls")
content, perr = providers.complete({ { role = "user", content = "hi" } }, { provider = "cli", command = "my-ai-cli run {prompt}" })
assert(not content and perr:match("argv table"), "provider command strings rejected")
vim.system = function(argv_arg, opts_arg)
  cli_call = { argv = argv_arg, opts = opts_arg }
  return {
    wait = function()
      return { code = 0, signal = 0, stdout = "cli ok\n", stderr = "" }
    end,
  }
end
content, perr = providers.complete({ { role = "user", content = "hi" } }, { provider = "cli", command = { "my-cli", "run", "$" } })
assert_eq(content, "cli ok", "cli provider accepts $ prompt shorthand")
assert(cli_call.argv[3]:match("user:\nhi"), "$ argv element expands to the model prompt")
assert_eq(cli_call.opts.stdin, nil, "$ counts as prompt placement; prompt not duplicated on stdin")
content, perr = providers.complete(
  { { role = "user", content = "50% done" } },
  { provider = "cli", command = { "my-cli", "run", "{prompt}" } }
)
assert(cli_call.argv[3]:match("50%% done"), "% in prompt stays literal through {prompt} substitution")
vim.system = original_system
local bad_login_argv, bad_login_err = auth.login_command({ provider = "codex", login_command = "codex login" })
assert(not bad_login_argv and bad_login_err:match("argv table"), "auth login_command strings rejected")

local original_provider_complete = providers.complete
state.data.long_term_goal = "Test long goal"
state.data.long_term_goal_source = "user"
state.data.short_term_goal = "Test short goal"
state.data.short_term_goal_source = "user"
config.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "openai_compatible" } })
providers.complete = function()
  return vim.json.encode({ suggestions = { { title = "Object wrapped suggestion", reason = "wrapped", confidence = 0.8 } } })
end
require("master-hand.suggestions").generate()
local found_wrapped = false
for _, sug in ipairs(state.data.suggestions) do
  if sug.title == "Object wrapped suggestion" then
    found_wrapped = true
  end
end
assert(found_wrapped, "provider JSON object suggestions list is unwrapped")
require("master-hand.suggestions").clear_reply_cache()
providers.complete = function()
  return vim.json.encode({ title = "plain object" })
end
require("master-hand.suggestions").generate()
local found_malformed = false
for _, sug in ipairs(state.data.suggestions) do
  if sug.id == "provider-parse-error" then
    found_malformed = true
  end
end
assert(found_malformed, "plain provider JSON object surfaces malformed advice")
providers.complete = original_provider_complete
state.data.long_term_goal = nil
state.data.long_term_goal_source = nil
state.data.short_term_goal = nil
state.data.short_term_goal_source = nil

local mh = require("master-hand")
mh.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "auto", name = "old", endpoint = "http://old" } })
vim.cmd("runtime plugin/master-hand.lua")
assert(vim.fn.maparg("<Plug>(MasterHandToggle)", "n") ~= "", "<Plug>(MasterHandToggle) is mapped")
state.set_suggestions({ schema.suggestion({ title = "Toggle smoke" }) })
mh.toggle()
assert(ui.is_open(), "toggle opens sidebar")
mh.toggle()
assert(not ui.is_open(), "toggle closes sidebar")

-- Sidebar must never steal focus by default (dogfood regression).
local editor_win = vim.api.nvim_get_current_win()
ui.open()
assert(ui.is_open(), "sidebar opens without focus")
assert_eq(vim.api.nvim_get_current_win(), editor_win, "open keeps cursor in editing window by default")
mh.open()
assert_eq(vim.api.nvim_get_current_win(), ui.win, "repeat :MH focuses sidebar")
ui.close()
config.setup({ proactivity = "passive", storage = { enabled = false }, ui = { focus = true } })
ui.open()
assert_eq(vim.api.nvim_get_current_win(), ui.win, "ui.focus=true focuses sidebar on open")
ui.close()
config.setup({
  proactivity = "passive",
  storage = { enabled = false },
  model = { provider = "auto", name = "old", endpoint = "http://old" },
})
assert_eq(type(mh.statusline()), "string", "statusline returns string")
state.data.pending_actions = {}
local status_action = actions.create({ type = "command", title = "Pending statusline", argv = { "git", "status" } })
state.set_suggestions({ schema.suggestion({ title = "Statusline pending" }) })
assert(mh.statusline():match("!1"), "statusline reports pending approvals")
actions.reject(status_action.id)
state.data.pending_actions = {}
local old_loading = state.data.loading
state.data.loading = true
assert(mh.statusline():match("MH"), "statusline reports loading")
state.data.loading = old_loading
mh.model({ "ollama", "qwen3-coder-local:latest" })
assert_eq(config.get().model.provider, "ollama", ":MHModel sets provider")
assert_eq(config.get().model.name, "qwen3-coder-local:latest", ":MHModel sets model name")
mh.model({ "openai", "gpt-5.5" })
assert_eq(config.get().model.provider, "openai_compatible", ":MHModel openai maps to OpenAI-compatible provider")
assert_eq(config.get().model.name, "gpt-5.5", ":MHModel openai sets model name")
assert_eq(config.get().model.endpoint, "https://api.openai.com/v1/chat/completions", ":MHModel openai sets default endpoint")
assert_eq(config.get().model.api_key_env, "OPENAI_API_KEY", ":MHModel openai sets default api env")
mh.model({ "fixed", "ollama", "one-model" })
assert_eq(config.get().model.selection, "fixed", ":MHModel fixed locks selection")
assert_eq(config.get().model.provider, "ollama", ":MHModel fixed preserves provider parsing")
assert_eq(config.get().model.name, "one-model", ":MHModel fixed sets one model")
mh.model({ "selection=auto" })
assert_eq(config.get().model.selection, "auto", ":MHModel selection=auto re-enables routing")
mh.model({ "gpt-5.5" })
assert_eq(config.get().model.provider, "openai_compatible", ":MHModel infers OpenAI for versioned gpt models")
assert_eq(config.get().model.name, "gpt-5.5", ":MHModel keeps inferred OpenAI model name")
mh.model({ "gpt-oss:120b" })
assert_eq(config.get().model.provider, "ollama", ":MHModel does not treat gpt-oss as OpenAI")
assert_eq(config.get().model.name, "gpt-oss:120b", ":MHModel keeps gpt-oss model name")
mh.model({ "ollama-cloud", "gpt-oss:120b" })
assert_eq(config.get().model.provider, "ollama", ":MHModel ollama-cloud uses Ollama provider")
assert_eq(config.get().model.name, "gpt-oss:120b", ":MHModel ollama-cloud sets model name")
assert_eq(config.get().model.endpoint, "https://ollama.com/api/chat", ":MHModel ollama-cloud sets cloud endpoint")
assert_eq(config.get().model.api_key_env, "OLLAMA_API_KEY", ":MHModel ollama-cloud sets api env")
mh.model({ "auto" })
assert_eq(config.get().model.provider, "auto", ":MHModel auto sets provider")
assert_eq(config.get().model.name, nil, ":MHModel auto clears stale model name")
assert_eq(config.get().model.endpoint, nil, ":MHModel auto clears stale endpoint")
mh.model({ "openrouter", "anthropic/claude-sonnet-4.5" })
assert_eq(config.get().model.provider, "openrouter", ":MHModel openrouter sets provider")
assert_eq(config.get().model.name, "anthropic/claude-sonnet-4.5", ":MHModel openrouter sets model")
assert_eq(config.get().model.api_key_env, "OPENROUTER_API_KEY", ":MHModel openrouter sets default api env")
mh.auth({ "openai", "env:MASTER_HAND_TEST_OPENAI_KEY" })
assert_eq(config.get().model.provider, "openai_compatible", ":MHAuth can select provider")
assert_eq(config.get().model.api_key_env, "MASTER_HAND_TEST_OPENAI_KEY", ":MHAuth accepts env:VAR")
mh.auth({ "openrouter", "mh-secret" })
assert_eq(config.get().model.provider, "openrouter", ":MHAuth direct key can select provider")
assert_eq(vim.env.OPENROUTER_API_KEY, "mh-secret", ":MHAuth direct key stores process env")
assert_eq(config.get().model.api_key_env, "OPENROUTER_API_KEY", ":MHAuth direct key uses provider default env")
mh.auth({ "clear" })
assert_eq(vim.env.OPENROUTER_API_KEY, nil, ":MHAuth clear unsets process env")
mh.model({ "codex" })
assert_eq(config.get().model.provider, "codex", ":MHModel supports subscription-backed Codex provider")
assert_eq(config.get().model.api_key_env, nil, ":MHModel codex does not require api key env")
assert(auth.status(config.get().model):match("auth=account%-cli"), ":MHModel codex reports account cli auth")
mh.model({ "pi" })
assert_eq(config.get().model.provider, "pi", ":MHModel supports Pi as a background model provider")
assert_eq(config.get().model.api_key_env, nil, ":MHModel pi does not require api key env")
assert(auth.status(config.get().model):match("auth=account%-cli"), ":MHModel pi reports account cli auth")
mh.auth({ "claude" })
assert_eq(config.get().model.provider, "claude", ":MHAuth can select account cli provider without prompting for key")
local login_argv, termopen_called = nil, false
local original_login_system, original_termopen = vim.system, vim.fn.termopen
vim.system = function(argv_arg, _, cb_arg)
  login_argv = argv_arg
  if cb_arg then
    cb_arg({ code = 0, signal = 0, stdout = "", stderr = "" })
  end
  return { pid = 456 }
end
vim.fn.termopen = function()
  termopen_called = true
  return 1
end
mh.auth({ "codex", "login" })
assert_eq(login_argv, { "codex", "login" }, ":MHAuth login runs provider login command")
assert(not termopen_called, ":MHAuth login runs in background, no Neovim terminal window")
vim.system, vim.fn.termopen = original_login_system, original_termopen
mh.model({ "provider=openrouter", "model=anthropic/claude-sonnet-4.5", "api_key_env=OPENROUTER_API_KEY" })
assert_eq(config.get().model.provider, "openrouter", ":MHModel key=value sets provider")
assert_eq(config.get().model.name, "anthropic/claude-sonnet-4.5", ":MHModel model= maps to name")
assert_eq(config.get().model.api_key_env, "OPENROUTER_API_KEY", ":MHModel sets api key env")

-- bare :MHModel picker: provider choice -> live-fetched model list -> selection applied
local orig_list_models = providers.list_models
providers.list_models = function(_, cb)
  cb({
    { id = "claude-pick-me", context = 1000000, reasoning = true, cost_input = 5, cost_output = 25 },
    { id = "claude-other" },
  })
end
local orig_ui_select = vim.ui.select
vim.ui.select = function(items, _, on_choice)
  if type(items[1]) == "table" then
    for _, item in ipairs(items) do
      if item.value == "anthropic" then
        on_choice(item)
        return
      end
    end
  else
    assert_eq(items[1], "(type model name manually)", "model list picker offers manual entry escape hatch")
    assert(vim.tbl_contains(items, "claude-pick-me"), "model list picker shows fetched model ids")
    on_choice("claude-pick-me")
  end
end
mh.model({})
assert_eq(config.get().model.provider, "anthropic", "picker sets provider via live model list flow")
assert_eq(config.get().model.name, "claude-pick-me", "picker applies model chosen from fetched list")
providers.list_models = orig_list_models
vim.ui.select = orig_ui_select

state.data.long_term_goal = "Reset long"
state.data.long_term_goal_source = "user"
state.data.short_term_goal = "Reset short"
state.data.short_term_goal_source = "user"
state.data.feedback = { reset_one = "accepted" }
state.data.dismissed = { reset_two = true }
state.data.last_dismissed = { suggestion = schema.suggestion({ id = "reset-two", title = "Reset two" }), index = 1 }
state.set_suggestions({ schema.suggestion({ id = "reset-one", title = "Reset one" }) })
mh.reset("goals")
assert_eq(state.data.long_term_goal, nil, ":MHReset goals clears long-term goal")
assert_eq(state.data.short_term_goal, nil, ":MHReset goals clears short-term goal")
assert_eq(state.data.long_term_goal_source, "inferred", ":MHReset goals resets long-term source")
assert_eq(#state.data.suggestions, 1, ":MHReset goals leaves suggestions")
assert_eq(state.data.feedback.reset_one, "accepted", ":MHReset goals leaves feedback")
mh.reset("all")
assert_eq(#state.data.suggestions, 0, ":MHReset all clears suggestions")
assert_eq(next(state.data.feedback), nil, ":MHReset all clears feedback")
assert_eq(next(state.data.dismissed), nil, ":MHReset all clears dismissed ids")
local reset_invalid_ok, reset_invalid_err = pcall(mh.reset, "bogus")
assert(reset_invalid_ok, ":MHReset invalid arg does not throw: " .. tostring(reset_invalid_err))

local original_show_text = ui.show_text
local original_complete_async = providers.complete_async
local ask_called = false
ui.show_text = function(title, text)
  assert_eq(title, "Master Hand Answer", ":MHAsk answer title")
  assert_eq(text, "answer", ":MHAsk answer content")
end
providers.complete_async = function(messages, _, cb)
  ask_called = true
  assert(messages[1].content:match("read%-only repo assistant"), ":MHAsk uses read-only system prompt")
  cb("answer")
end
state.data.last_context = {
  root = vim.fn.getcwd(),
  branch = "test",
  open_buffers = {},
  changed_files = {},
  diagnostics = { errors = 0, warnings = 0 },
  related = {},
  symbols = {},
  repo_files = {},
  repo_index = {},
}
config.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "auto" } })
mh.ask("what is this repo")
assert(ask_called, ":MHAsk calls async provider")
ask_called = false
config.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "none" } })
local ask_none_ok, ask_none_err = pcall(mh.ask, "what is this repo")
assert(ask_none_ok, ":MHAsk provider=none does not throw: " .. tostring(ask_none_err))
assert(not ask_called, ":MHAsk provider=none skips provider call")
ui.show_text = original_show_text
providers.complete_async = original_complete_async
config.setup({ storage = { enabled = false } })

local original_notify = vim.notify
original_show_text = ui.show_text
original_complete_async = providers.complete_async
local original_diff_async = git.diff_async
local original_staged_diff_async = git.staged_diff_async
local notifications, shown_title, shown_text = {}, nil, nil
vim.notify = function(msg, level)
  table.insert(notifications, { msg = msg, level = level })
end
ui.show_text = function(title, text)
  shown_title = title
  shown_text = text
end
config.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "auto" } })
state.data.root = vim.fn.getcwd()
state.data.last_context = { long_term_goal = "Ship tests", short_term_goal = "Review diff" }
local review_called = false
git.diff_async = function(_, _, _, cb)
  cb("diff --git a/a.lua b/a.lua\n+return 2")
end
providers.complete_async = function(messages, _, cb)
  review_called = true
  assert(messages[1].content:match("read%-only reviewer"), ":MHReview uses reviewer prompt")
  cb("a.lua:1: high: bug. fix.")
end
mh.review()
assert(review_called, ":MHReview calls provider")
assert_eq(shown_title, "Master Hand Review", ":MHReview show_text title")
review_called = false
shown_title = nil
notifications = {}
git.diff_async = function(_, _, _, cb)
  cb("   \n")
end
mh.review()
assert(not review_called, ":MHReview blank diff skips provider")
assert(notifications[#notifications].msg:match("no uncommitted changes"), ":MHReview blank diff notifies")

shown_title = nil
providers.complete_async = function(messages, _, cb)
  assert(messages[1].content:match("conventional commit"), ":MHCommitMsg uses commit prompt")
  cb("feat: x")
end
git.staged_diff_async = function(_, _, cb)
  cb("staged diff")
end
mh.commit_msg()
assert_eq(vim.fn.getreg('"'), "feat: x", ":MHCommitMsg yanks unnamed register")
assert_eq(shown_title, "Master Hand Commit Message", ":MHCommitMsg show_text title")

local diag_ns = vim.api.nvim_create_namespace("master-hand-test-diagnostics")
local diag_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(diag_buf)
vim.api.nvim_buf_set_lines(diag_buf, 0, -1, false, { "local x = 1", "print(x)" })
vim.bo[diag_buf].filetype = "lua"
vim.diagnostic.set(diag_ns, diag_buf, { { lnum = 0, col = 6, message = "unused local x", severity = vim.diagnostic.severity.WARN } })
local explain_called = false
shown_title = nil
providers.complete_async = function(messages, _, cb)
  explain_called = true
  assert(messages[1].content:match("Explain this diagnostic"), ":MHExplain uses diagnostic prompt")
  cb("Unused local.")
end
mh.explain()
assert(explain_called, ":MHExplain calls provider")
assert_eq(shown_title, "Master Hand Explain", ":MHExplain show_text title")
vim.diagnostic.reset(diag_ns, diag_buf)
explain_called = false
notifications = {}
mh.explain()
assert(not explain_called, ":MHExplain no diagnostics skips provider")
assert(notifications[#notifications].msg:match("no diagnostics"), ":MHExplain no diagnostics notifies")

local pick_select = vim.ui.select
state.data.last_context =
  { root = vim.fn.getcwd(), branch = "test", open_buffers = {}, changed_files = {}, diagnostics = { errors = 0, warnings = 0 } }
state.set_suggestions({ schema.suggestion({ id = "pick-one", title = "Pick me", confidence = 0.7 }) })
local select_step = 0
vim.ui.select = function(items, _, cb)
  select_step = select_step + 1
  if select_step == 1 then
    cb(items[1])
  else
    cb("dismiss")
  end
end
mh.pick()
assert_eq(#state.data.suggestions, 0, ":MHPick dismiss removes suggestion")
state.set_suggestions({})
local pick_empty_ok, pick_empty_err = pcall(mh.pick)
assert(pick_empty_ok, ":MHPick no suggestions does not throw: " .. tostring(pick_empty_err))
vim.ui.select = pick_select

local yank_suggestion =
  schema.suggestion({ title = "Yank this prompt", reason = "copy it", files = { "lua/master-hand/init.lua" }, next_action = "test" })
state.set_suggestions({ yank_suggestion })
local yank_prompt = agent.prompt(yank_suggestion)
assert(yank_prompt ~= "" and yank_prompt:match("Yank this prompt"), "agent prompt helper builds yankable prompt")
mh.yank_suggestion_prompt(yank_suggestion)
assert(vim.fn.getreg('"'):match("Yank this prompt"), "yank helper stores suggestion prompt")

vim.notify = original_notify
ui.show_text = original_show_text
providers.complete_async = original_complete_async
git.diff_async = original_diff_async
git.staged_diff_async = original_staged_diff_async
config.setup({ storage = { enabled = false } })

local original_state_file = storage.state_file
local original_intro_notify = vim.notify
local intro_dir = vim.fn.tempname()
vim.fn.mkdir(intro_dir, "p")
storage.state_file = function(root)
  if root == nil or root == "" then
    return intro_dir .. "/state.json"
  end
  return intro_dir .. "/project.json"
end
vim.notify = function() end
state.data.seen_intro = false
mh.setup({ proactivity = "passive", storage = { enabled = true }, model = { provider = "none" } })
assert_eq(state.data.seen_intro, true, "fresh setup marks first-run intro seen")
assert_eq(storage.load(state.data.root).seen_intro, true, "first-run intro flag persists per project")
storage.state_file = original_state_file
vim.notify = original_intro_notify
vim.fn.delete(intro_dir, "rf")
config.setup({ storage = { enabled = false } })

local show_twice_ok, show_twice_err = pcall(function()
  ui.show_text("Master Hand Answer", "first")
  ui.show_text("Master Hand Answer", "second")
end)
assert(show_twice_ok, "show_text reuses buffer for repeated title: " .. tostring(show_twice_err))
local reused = ui.text_bufs["Master Hand Answer"]
assert_eq(vim.api.nvim_buf_get_lines(reused, 0, -1, false), { "second" }, "show_text replaces content in reused buffer")

state.data.pending_actions = {}
local diff_mod = require("master-hand.diff")
local original_apply = diff_mod.apply
local pending = actions.create({ type = "proposed_edit", title = "Broken diff", root = vim.fn.getcwd(), diff = "bad" })
diff_mod.apply = function()
  return false, "stale patch"
end
mh.approve(pending.id)
assert(actions.get(pending.id), "failed apply keeps action pending")
diff_mod.apply = function()
  return true
end
mh.approve(pending.id)
assert_eq(actions.get(pending.id), nil, "successful apply approves action")
diff_mod.apply = original_apply
state.data.pending_actions = {}

providers.complete = function()
  error("sync model should not run during :MH open")
end
local async_calls = {}
providers.complete_async = function(messages, _, cb)
  table.insert(async_calls, { messages = messages, cb = cb })
end
state.set_suggestions({})
require("master-hand").setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "auto" } })
-- Typing-triggered suggest path must never block: any handle:wait() during the
-- async suggest chain is a freeze regression, so make it fatal here.
local waitfree_system = vim.system
vim.system = function(...)
  local handle = waitfree_system(...)
  return setmetatable({}, {
    __index = function(_, key)
      if key == "wait" then
        error("blocking :wait() reached the async suggest path")
      end
      local value = handle[key]
      if type(value) == "function" then
        return function(_, ...)
          return value(handle, ...)
        end
      end
      return value
    end,
  })
end
require("master-hand").open()
assert(state.data.loading, ":MH shows loading state while model runs")
assert(
  vim.wait(2000, function()
    return #state.data.suggestions > 0
  end),
  ":MH shows local suggestions from async quick snapshot while model runs"
)
assert(
  vim.wait(10000, function()
    return #async_calls == 1
  end),
  ":MH scans project then starts one combined model call"
)
assert(async_calls[1].messages[1].content:match("Do two things in one reply"), ":MH combined call covers goal inference and suggestions")
assert(
  state.data.last_context.repo_index and state.data.last_context.repo_index.files_seen > 0,
  ":MH async path scans project before the model call"
)
assert(ui.guidance():match(":MHCancel"), "loading guidance offers cancellation")
state.data._short_goal_before_cancel = state.data.short_term_goal
assert(require("master-hand").cancel(), ":MHCancel cancels an active suggestion request")
assert(not state.data.loading, ":MHCancel stops loading immediately")
async_calls[1].cb('{"long_term_goal":"Stale long goal","short_term_goal":"Stale short goal","confidence":0.9,"suggestions":[]}')
assert_eq(state.data.short_term_goal, state.data._short_goal_before_cancel, "cancelled suggestion callback cannot update goals")
state.data._short_goal_before_cancel = nil
assert(not require("master-hand").cancel(), ":MHCancel reports no work after cancellation")
require("master-hand").suggest()
assert(
  vim.wait(10000, function()
    return #async_calls == 2
  end),
  "suggestions can restart after cancellation"
)
async_calls[2].cb('{"long_term_goal":"Async long goal","short_term_goal":"Async short goal","confidence":0.9,"suggestions":[]}')
assert(#async_calls == 2, "goal and suggestions use one model call per refresh")
assert(not state.data.loading, "loading stops after async model finishes")
assert_eq(state.data.short_term_goal, "Async short goal", "async path refines short-term goal")
vim.system = waitfree_system
require("master-hand").close()

require("master-hand.suggestions").clear_reply_cache()
providers.complete = function()
  return nil, "boom"
end
require("master-hand").setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "auto" } })
require("master-hand.suggestions").generate()
for _, sug in ipairs(state.data.suggestions) do
  assert(sug.id ~= "provider-error", "auto provider failures stay hidden")
end

require("master-hand.suggestions").clear_reply_cache()
providers.complete = function(messages)
  assert(messages[1].content:match("Do two things in one reply"), "generate uses the combined prompt")
  return '{"long_term_goal":"Model inferred long goal","short_term_goal":"Model inferred short goal","confidence":0.9,"suggestions":[]}'
end
require("master-hand").setup({ proactivity = "passive", storage = { enabled = false } })
require("master-hand.suggestions").generate()
assert(#state.data.suggestions > 0, "fallback suggestions exist")
assert(state.data.short_term_goal and state.data.short_term_goal ~= "", "short-term goal is always inferred")
assert(state.data.long_term_goal and state.data.long_term_goal ~= "", "long-term goal is always inferred")
assert(state.data.short_term_goal_source == "model", "default short-term goal refined by model")
require("master-hand").set_goal("Ship explicit goal override")
assert(state.data.long_term_goal == "Ship explicit goal override", "user goal steers long-term intent")
assert(state.data.long_term_goal_source == "user", "user steering source tracked")
assert(state.data.short_term_goal and state.data.short_term_goal ~= "", "short-term goal remains available")
require("master-hand").set_next("Finish explicit next step")
assert_eq(state.data.short_term_goal, "Finish explicit next step", "user can set short-term next step")
assert_eq(state.data.short_term_goal_source, "user", "short-term next step source tracked")
require("master-hand.context").snapshot({ quick = true })
assert_eq(state.data.short_term_goal, "Finish explicit next step", "snapshot preserves user short-term next step")
require("master-hand").set_next("")
assert_eq(state.data.short_term_goal_source, "inferred", ":MHNext without args resets short-term inference")

state.data.root = vim.fn.getcwd()
state.data.last_context = {
  root = vim.fn.getcwd(),
  branch = "test",
  open_buffers = {},
  changed_files = { "lua/master-hand/init.lua" },
  diagnostics = { errors = 0, warnings = 0 },
}
state.set_suggestions({
  schema.suggestion({
    title = "Wire approved suggestions to agent",
    reason = "approval should leave Neovim",
    files = { "lua/master-hand/init.lua" },
    next_action = "send to coding agent",
  }),
})
local prompt = agent.prompt(state.data.suggestions[1])
assert(prompt:match("Wire approved suggestions to agent"), "agent prompt includes suggestion title")
assert(prompt:match("lua/master%-hand/init%.lua"), "agent prompt includes files")
local argv = agent.argv({ command = { "fake-agent", "--cwd", "{root}", "--task", "{prompt}" } }, "hello", "/tmp/repo")
assert_eq(argv, { "fake-agent", "--cwd", "/tmp/repo", "--task", "hello" }, "agent command templates expand root/prompt")
local captured = nil
original_system = vim.system
vim.system = function(argv_arg, opts_arg, cb_arg)
  captured = { argv = argv_arg, opts = opts_arg }
  if cb_arg then
    cb_arg({ code = 0, signal = 0, stdout = "", stderr = "" })
  end
  return {
    pid = 123,
    wait = function()
      return { code = 0, signal = 0, stdout = vim.fn.getcwd() .. "\n", stderr = "" }
    end,
  }
end
require("master-hand").setup({
  proactivity = "passive",
  storage = { enabled = false },
  agent = { enabled = true, command = { "fake-agent", "--task", "{prompt}" }, auto_checktime = false },
})
require("master-hand").approve_suggestion(1)
assert(captured and captured.argv[1] == "fake-agent", "approved suggestion dispatches configured agent command")
assert(captured.argv[3]:match("Wire approved suggestions to agent"), "agent receives approved suggestion prompt")
assert_eq(state.data.feedback[state.data.suggestions[1].id], "accepted", "agent handoff records accepted feedback")
vim.system = original_system

require("master-hand").setup({
  proactivity = "passive",
  storage = { enabled = false },
  agent = { enabled = true, adapter = "terminal", executable = "definitely-missing-master-hand-exe-xyz", auto_checktime = false },
})
local sent, send_err = agent.dispatch(schema.suggestion({ title = "Missing terminal agent" }))
assert(not sent and send_err:match("agent executable not found"), "missing terminal agent returns clean error")

-- Position-aware :MHModel completion.
local completion = require("master-hand.complete")
local first_arg = completion.model_complete("", ":MHModel ", 9)
assert(vim.tbl_contains(first_arg, "ollama") and vim.tbl_contains(first_arg, "auto"), "first arg completes providers")
assert(vim.tbl_contains(first_arg, "show") and vim.tbl_contains(first_arg, "fixed"), "first arg offers show/fixed")
assert(vim.tbl_contains(first_arg, "provider="), "first arg offers key= stubs")
assert_eq(completion.model_complete("selection=a", ":MHModel selection=a", 20), { "selection=auto" }, "selection= value completion")
local provider_vals = completion.model_complete("provider=o", ":MHModel provider=o", 19)
assert(
  vim.tbl_contains(provider_vals, "provider=ollama") and vim.tbl_contains(provider_vals, "provider=openai"),
  "provider= completes provider values"
)
assert_eq(
  completion.model_complete("cloud_policy=b", ":MHModel cloud_policy=b", 23),
  { "cloud_policy=best" },
  "cloud_policy= value completion"
)
assert_eq(completion.model_complete("endpoint=x", ":MHModel endpoint=x", 19), {}, "non-enumerated key= has no value completion")
completion.set_ollama_cache({ "qwen3-coder:latest", "llama3:latest" })
assert_eq(completion.model_complete("qw", ":MHModel ollama qw", 19), { "qwen3-coder:latest" }, "ollama second arg uses injected cache")
assert_eq(
  completion.model_complete("qw", ":MHModel fixed ollama qw", 25),
  { "qwen3-coder:latest" },
  "fixed recurses into ollama model completion"
)
-- API provider second arg completes from the live-fetched model cache.
local orig_list_models_fn = providers.list_models
local list_probe_calls = {}
providers.list_models = function(probe, cb)
  table.insert(list_probe_calls, probe.provider)
  cb(nil, "offline")
end
assert_eq(completion.model_complete("", ":MHModel openai ", 16), {}, "cold model cache completes nothing and kicks off background refresh")
assert_eq(list_probe_calls[1], "openai_compatible", "cold cache refresh probes the provider model list")
providers.list_models = orig_list_models_fn
completion.set_models_cache("anthropic", { "claude-sonnet-4-5", "claude-opus-4-6" })
assert_eq(
  completion.model_complete("claude-s", ":MHModel anthropic claude-s", 27),
  { "claude-sonnet-4-5" },
  "anthropic second arg completes cached model ids"
)
assert_eq(
  completion.model_complete("model=claude-o", ":MHModel provider=anthropic model=claude-o", 43),
  { "model=claude-opus-4-6" },
  "model= completes model ids using provider= from cmdline"
)

-- parse_ollama_names ranks coder/code/qwen first and drops the header row.
local ollama_names = providers.parse_ollama_names(table.concat({
  "NAME                 ID      SIZE",
  "llama3:latest        aaa     4GB",
  "qwen3-coder:latest   bbb     9GB",
  "mistral:latest       ccc     4GB",
}, "\n"))
assert_eq(ollama_names[1], "qwen3-coder:latest", "parse_ollama_names prefers coder/qwen model first")
assert_eq(#ollama_names, 3, "parse_ollama_names excludes header row")
assert(
  vim.tbl_contains(ollama_names, "llama3:latest") and vim.tbl_contains(ollama_names, "mistral:latest"),
  "parse_ollama_names lists all installed models"
)

-- :MHModel show prints summary without opening the interactive picker.
local orig_select, orig_input = vim.ui.select, vim.ui.input
vim.ui.select = function()
  error(":MHModel show must not open the picker")
end
vim.ui.input = function()
  error(":MHModel show must not prompt for input")
end
mh.model({ "show" })
vim.ui.select, vim.ui.input = orig_select, orig_input

-- Interactive picker apply path: choose ollama then a specific installed model.
local orig_list = providers.list_ollama_models
providers.list_ollama_models = function(cb)
  cb({ "qwen3-coder:latest", "llama3:latest" })
end
vim.ui.select = function(items, _, on_choice)
  if type(items[1]) == "table" then
    for _, item in ipairs(items) do
      if item.value == "ollama" then
        on_choice(item)
        return
      end
    end
  else
    on_choice("qwen3-coder:latest")
  end
end
vim.ui.input = function()
  error("picker must not prompt for input when a model is selected")
end
mh.model({})
assert_eq(config.get().model.provider, "ollama", "interactive picker sets chosen provider")
assert_eq(config.get().model.name, "qwen3-coder:latest", "interactive picker sets chosen model name")
vim.ui.select, vim.ui.input = orig_select, orig_input
providers.list_ollama_models = orig_list

-- snapshot_async mirrors the sync snapshot shape and coalesces concurrent runs.
local context_mod = require("master-hand.context")
config.setup({ storage = { enabled = false } })
state.data.root = vim.fn.getcwd()
local sync_snap = context_mod.snapshot({ quick = false })
local async_snap, async_snap2
context_mod.snapshot_async({ quick = false }, function(snap)
  async_snap = snap
end)
context_mod.snapshot_async({ quick = false }, function(snap)
  async_snap2 = snap
end)
assert(async_snap == nil and async_snap2 == nil, "snapshot_async never completes synchronously")
assert(
  vim.wait(15000, function()
    return async_snap ~= nil and async_snap2 ~= nil
  end),
  "snapshot_async eventually calls every queued callback"
)
assert(async_snap == async_snap2, "back-to-back snapshot_async requests coalesce onto one in-flight run")
local function key_set(t)
  local keys = {}
  for key in pairs(t) do
    keys[key] = true
  end
  return keys
end
assert_eq(key_set(async_snap), key_set(sync_snap), "async snapshot has the same top-level keys as sync snapshot")
assert(
  async_snap.repo_index.files_seen and async_snap.repo_index.files_seen > 0,
  "async snapshot builds the repo index without blocking git calls"
)
assert_eq(state.data.last_context, async_snap, "async snapshot caches last_context for UI consumers")

-- Feature batch 3: local utility commands and sidebar history.
local infer_tmp = vim.fn.tempname()
vim.fn.mkdir(infer_tmp, "p")
vim.fn.writefile({ "[package]", 'name = "mh-test"' }, infer_tmp .. "/Cargo.toml")
assert_eq(testcmd.infer(infer_tmp), { "cargo", "test" }, "testcmd detects Cargo.toml")
vim.fn.delete(infer_tmp .. "/Cargo.toml")
local inferred_empty, infer_empty_err = testcmd.infer(infer_tmp)
assert(not inferred_empty and infer_empty_err:match("no test setup"), "testcmd reports missing setup")
vim.fn.delete(infer_tmp, "rf")
local repo_test_argv, repo_test_err = testcmd.infer(vim.fn.getcwd())
assert(repo_test_argv and repo_test_argv[1], "testcmd detects repo test command: " .. tostring(repo_test_err))

state.data.pending_actions = {}
local original_infer = testcmd.infer
testcmd.infer = function()
  return { "git", "status" }
end
config.setup({ storage = { enabled = false }, commands = { allowlist = { "git" } } })
mh.test()
local pending_tests = actions.list()
assert_eq(#pending_tests, 1, ":MHTest queues inferred command")
assert_eq(pending_tests[1].argv, { "git", "status" }, ":MHTest keeps argv command")
actions.reject(pending_tests[1].id)
testcmd.infer = function()
  return nil, "no test setup detected"
end
local notify_count = 0
original_notify = vim.notify
vim.notify = function(msg, level)
  notify_count = notify_count + 1
  assert(msg:match("no test setup"), ":MHTest nil path notifies inference error")
  assert_eq(level, vim.log.levels.WARN, ":MHTest nil path warns")
end
mh.test()
assert_eq(#actions.list(), 0, ":MHTest nil path does not queue action")
vim.notify = original_notify
testcmd.infer = original_infer
config.setup({ storage = { enabled = false } })
state.data.pending_actions = {}
mh.run_command({ "python", "-c", "print(1)" })
local risky = actions.list()[1]
assert(risky and risky.risk == "interpreter", ":MHRun marks interpreter commands as higher risk")
actions.reject(risky.id)

local original_changed_files_async = git.changed_files_async
git.changed_files_async = function(_, cb)
  cb({ { file = "lua/master-hand/init.lua", status = " M" }, { file = "README.md", status = "??" } })
end
state.data.root = vim.fn.getcwd()
mh.changed()
local qf = vim.fn.getqflist({ title = 1, items = 1 })
assert_eq(qf.title, "Master Hand Changed", ":MHChanged quickfix title")
assert_eq(#qf.items, 2, ":MHChanged populates quickfix")
git.changed_files_async = original_changed_files_async

local original_select = vim.ui.select
local original_ui_show_text = ui.show_text
local original_notify_batch3 = vim.notify
state.data.feedback = {}
state.data.dismissed = {}
state.data.last_dismissed = nil
state.set_suggestions({
  schema.suggestion({ id = "undo-one", title = "Undo me" }),
  schema.suggestion({ id = "undo-two", title = "Keep me" }),
})
local select_step = 0
vim.ui.select = function(items, _, cb)
  select_step = select_step + 1
  if select_step == 1 then
    cb(items[1])
  else
    cb("dismiss")
  end
end
mh.pick()
assert_eq(#state.data.suggestions, 1, "dismiss removes suggestion")
assert_eq(state.data.suggestions[1].id, "undo-two", "dismiss keeps later suggestion")
mh.undo_dismiss()
assert_eq(#state.data.suggestions, 2, "undo restores dismissed suggestion")
assert_eq(state.data.suggestions[1].id, "undo-one", "undo restores at original index")
assert_eq(state.data.feedback["undo-one"], nil, "undo clears feedback entry")
local nothing_restore = false
vim.notify = function(msg)
  if msg:match("nothing to restore") then
    nothing_restore = true
  end
end
mh.undo_dismiss()
assert(nothing_restore, "second undo reports nothing to restore")
assert_eq(#state.data.suggestions, 2, "second undo leaves suggestions unchanged")

state.data.feedback = { ["hist-one"] = "accepted", ["undo-one"] = "dismissed" }
state.data.feedback_log = {
  { id = "hist-one", title = "History title", action = "accepted", time = 3600 },
  { id = "undo-one", title = "Undo me", action = "dismissed", time = 3600 },
}
state.data.recent_edits = { { file = "lua/master-hand/init.lua", line = "local x = 1", time = 3600 } }
state.set_suggestions({ schema.suggestion({ id = "hist-one", title = "History title" }) })
local history_title, history_text
ui.show_text = function(title, text)
  history_title = title
  history_text = text
end
mh.history()
assert_eq(history_title, "Master Hand History", ":MHHistory show_text title")
assert(history_text:match("History title"), ":MHHistory resolves visible suggestion title")
assert(history_text:match("accepted=1") and history_text:match("dismissed=1"), ":MHHistory summarizes feedback counts")
assert(history_text:match("accept rate 50%%"), ":MHHistory reports acceptance rate")
state.data.feedback = {}
state.data.feedback_log = {}
state.data.recent_edits = {}
local empty_history = false
vim.notify = function(msg)
  if msg:match("no history yet") then
    empty_history = true
  end
end
mh.history()
assert(empty_history, ":MHHistory empty state notifies")
vim.ui.select = original_select
ui.show_text = original_ui_show_text
vim.notify = original_notify_batch3

-- Agent handoff lifecycle: track handles, stop_all kills, natural exit untracks.
local killed, dispatch_opts, exit_cb = {}, nil, nil
original_system = vim.system
vim.system = function(_, opts_arg, cb_arg)
  dispatch_opts = opts_arg
  exit_cb = cb_arg
  return {
    pid = 4242,
    kill = function(_, sig)
      table.insert(killed, sig)
    end,
    wait = function()
      return { code = 0, signal = 0, stdout = vim.fn.getcwd() .. "\n", stderr = "" }
    end,
  }
end
require("master-hand").setup({
  proactivity = "passive",
  storage = { enabled = false },
  agent = { enabled = true, command = { "fake-agent", "{prompt}" }, auto_checktime = false },
})
local handoff = agent.dispatch(schema.suggestion({ title = "Long-running handoff" }))
assert(handoff and handoff.handle, "dispatch returns the live agent handle")
assert_eq(dispatch_opts.timeout, nil, "agent handoff has no kill timeout by default")
agent.stop_all()
assert_eq(killed, { 15 }, "stop_all kills tracked agent processes")
agent.stop_all()
assert_eq(killed, { 15 }, "stop_all clears tracked handles after killing")

killed = {}
require("master-hand").setup({
  proactivity = "passive",
  storage = { enabled = false },
  agent = { enabled = true, command = { "fake-agent", "{prompt}" }, timeout_ms = 1234, auto_checktime = false },
})
local exited = false
handoff = agent.dispatch(schema.suggestion({ title = "Bounded handoff" }), function()
  exited = true
end)
assert(handoff and handoff.handle, "bounded dispatch returns the live agent handle")
assert_eq(dispatch_opts.timeout, 1234, "agent.timeout_ms bounds the spawned agent process")
exit_cb({ code = 0, signal = 0, stdout = "", stderr = "" })
assert(
  vim.wait(1000, function()
    return exited
  end),
  "agent exit callback runs on the main loop"
)
agent.stop_all()
assert_eq(killed, {}, "processes that exit on their own leave the tracking table")
vim.system = original_system

-- rg is optional: a failing/missing rg spawn degrades to no hits, never throws.
original_system = vim.system
vim.system = function()
  error("ENOENT: no such file or directory (cmd): 'rg'")
end
assert_eq(search.rg(vim.fn.getcwd(), "someterm"), {}, "search.rg degrades to empty when rg spawn fails")
assert_eq(search.related_to_goal(vim.fn.getcwd(), "add configurable keybindings"), {}, "related_to_goal degrades when rg spawn fails")
local rg_async_hits
search.rg_async(vim.fn.getcwd(), "someterm", 5, function(hits)
  rg_async_hits = hits
end)
assert(
  vim.wait(1000, function()
    return rg_async_hits ~= nil
  end),
  "rg_async callback still runs on spawn failure"
)
assert_eq(rg_async_hits, {}, "rg_async degrades to empty when rg spawn fails")
vim.system = original_system

-- Visual-range ask/explain: selection capture and prompt payloads.
local prompts = require("master-hand.prompts")
local sel_buf = vim.api.nvim_create_buf(false, true)
-- Simulate a real file buffer: context only captures buftype == "" buffers.
vim.bo[sel_buf].buftype = ""
vim.api.nvim_buf_set_lines(sel_buf, 0, -1, false, { "line one", "line two", "line three" })
vim.api.nvim_set_current_buf(sel_buf)
local mh_init = require("master-hand")
assert_eq(mh_init.selection_from_range(nil), nil, "no range means no selection")
local sel = mh_init.selection_from_range({ 2, 3 })
assert_eq(sel.start_line, 2, "selection start line")
assert_eq(sel.end_line, 3, "selection end line")
assert(sel.text:match("^2: line two\n3: line three$"), "selection text is numbered buffer lines")
local clamped = mh_init.selection_from_range({ 0, 99 })
assert_eq(clamped.start_line, 1, "selection clamps start to buffer top")
assert_eq(clamped.end_line, 3, "selection clamps end to buffer bottom")
local original_context_cfg = config.get().context.max_file_bytes
config.get().context.max_file_bytes = 12
local truncated = mh_init.selection_from_range({ 1, 3 })
assert_eq(truncated.truncated, true, "selection respects context.max_file_bytes")
config.get().context.max_file_bytes = original_context_cfg
vim.api.nvim_buf_set_name(sel_buf, vim.fn.getcwd() .. "/mh-current-test.lua")
config.setup({ storage = { enabled = false }, observation = { git = false, diagnostics = false, edits = false } })
state.data.root = vim.fn.getcwd()
state.data.long_term_goal, state.data.short_term_goal = nil, nil
state.data.long_term_goal_source, state.data.short_term_goal_source = "inferred", "inferred"
local current_snap = require("master-hand.context").snapshot({ quick = true })
assert_eq(current_snap.current_buffer.file, "mh-current-test.lua", ":MH snapshot captures current buffer file")
assert(current_snap.current_buffer.text:match("line two"), ":MH snapshot carries current buffer contents")
assert(
  current_snap.short_term_goal:match("Check current code in mh%-current%-test%.lua"),
  ":MH infers current-code focus when no other evidence"
)
config.setup({ storage = { enabled = false } })

local ask_msgs = prompts.ask({ root = "/repo" }, "what does this do?", { file = "a.lua", start_line = 2, end_line = 3, text = "2: x" })
local ask_payload = vim.json.decode(ask_msgs[2].content)
assert_eq(ask_payload.selection.file, "a.lua", "ask prompt carries the selection")
local ask_no_sel = vim.json.decode(prompts.ask({ root = "/repo" }, "q")[2].content)
assert_eq(ask_no_sel.selection, nil, "ask prompt omits selection when absent")
local ask_current =
  vim.json.decode(prompts.ask({ root = "/repo", current_buffer = { file = "a.lua", text = "local x = 1" } }, "q")[2].content)
assert_eq(ask_current.context.current_buffer.file, "a.lua", "ask prompt carries current buffer context")

local explain_diag = prompts.explain({ message = "boom" }, "1: x", { file = "a.lua" })
assert(explain_diag[1].content:match("diagnostic"), "explain prompt targets diagnostic when present")
local explain_code = prompts.explain(nil, "1: x", { file = "a.lua" })
assert(explain_code[1].content:match("code snippet"), "explain prompt targets snippet without diagnostic")
assert_eq(vim.json.decode(explain_code[2].content).snippet, "1: x", "explain prompt carries snippet")

-- Local heuristic rules: pure functions of a synthetic snapshot table.
local suggestions = require("master-hand.suggestions")
config.setup({ storage = { enabled = false } })
local function base_snap(over)
  local snap = {
    short_term_goal = "",
    short_term_goal_source = "inferred",
    long_term_goal = "",
    related = {},
    open_buffers = {},
    recent_edits = {},
    diagnostics = { errors = 0, warnings = 0, info = 0, hints = 0, files = {} },
    changed_files = {},
    changed = {},
    diff = "",
    repo_files = {},
    repo_index = {},
  }
  for k, v in pairs(over or {}) do
    snap[k] = v
  end
  return snap
end
local function find_sug(list, id)
  for _, s in ipairs(list) do
    if s.id == id then
      return s
    end
  end
  return nil
end
local function has_sug(list, id)
  return find_sug(list, id) ~= nil
end

assert_eq(type(suggestions.local_suggestions), "function", "suggestions exposes local_suggestions entry point")
local current_goal = suggestions.local_suggestions(
  base_snap({ short_term_goal = "Check current code in lua/current.lua", current_buffer = { file = "lua/current.lua" } })
)
assert_eq(find_sug(current_goal, "goal-plan").files, { "lua/current.lua" }, "goal-plan points at current buffer when no changed files")

-- merge-conflict: unmerged git status, or conflict markers in the diff.
local conflict_status =
  suggestions.local_suggestions(base_snap({ changed = { { status = "UU", file = "a.lua" } }, changed_files = { "a.lua" } }))
assert(has_sug(conflict_status, "merge-conflict"), "merge-conflict fires on unmerged (UU) git status")
assert_eq(find_sug(conflict_status, "merge-conflict").confidence, 0.9, "merge-conflict is high confidence")
assert(
  has_sug(
    suggestions.local_suggestions(base_snap({ changed = { { status = "AA", file = "a.lua" } }, changed_files = { "a.lua" } })),
    "merge-conflict"
  ),
  "merge-conflict fires on both-added (AA)"
)
assert(
  has_sug(
    suggestions.local_suggestions(base_snap({ diff = "@@\n<<<<<<< HEAD\nx\n=======\ny\n>>>>>>> other\n", changed_files = { "a.lua" } })),
    "merge-conflict"
  ),
  "merge-conflict fires on diff conflict markers"
)
assert(
  not has_sug(
    suggestions.local_suggestions(
      base_snap({ changed = { { status = " M", file = "a.lua" } }, changed_files = { "a.lua" }, diff = "@@\n+clean line" })
    ),
    "merge-conflict"
  ),
  "merge-conflict does not fire on a clean modified file"
)

-- oversized-diff: near the max_diff_bytes bound, or many changed files.
local big_diff = string.rep("+x\n", 8000) -- ~24000 bytes, over 90% of the 24000 default
assert(
  has_sug(suggestions.local_suggestions(base_snap({ diff = big_diff, changed_files = { "a.lua" } })), "oversized-diff"),
  "oversized-diff fires on a large diff"
)
local many_files = {}
for i = 1, 12 do
  many_files[i] = "f" .. i .. ".lua"
end
assert(
  has_sug(suggestions.local_suggestions(base_snap({ changed_files = many_files })), "oversized-diff"),
  "oversized-diff fires on many changed files"
)
assert(
  not has_sug(suggestions.local_suggestions(base_snap({ diff = "@@\n+small", changed_files = { "a.lua", "b.lua" } })), "oversized-diff"),
  "oversized-diff stays quiet on a small change"
)

-- tests-not-updated: source changed, no test touched, but repo has a test suite.
local needs_tests =
  suggestions.local_suggestions(base_snap({ changed_files = { "lua/foo.lua" }, repo_index = { tests = { "tests/run.lua" } } }))
assert(has_sug(needs_tests, "tests-not-updated"), "tests-not-updated fires when source changes and repo has tests")
assert_eq(find_sug(needs_tests, "tests-not-updated").files, { "lua/foo.lua" }, "tests-not-updated lists the changed source files")
assert(
  not has_sug(
    suggestions.local_suggestions(
      base_snap({ changed_files = { "lua/foo.lua" }, repo_index = { tests = {} }, repo_files = { "lua/foo.lua", "README.md" } })
    ),
    "tests-not-updated"
  ),
  "tests-not-updated guarded off when repo has no tests"
)
assert(
  not has_sug(
    suggestions.local_suggestions(
      base_snap({ changed_files = { "lua/foo.lua", "tests/foo_spec.lua" }, repo_index = { tests = { "tests/run.lua" } } })
    ),
    "tests-not-updated"
  ),
  "tests-not-updated does not fire when a test file is among the changes"
)
assert(
  has_sug(
    suggestions.local_suggestions(base_snap({ changed_files = { "src/x.py" }, repo_files = { "tests/test_x.py" } })),
    "tests-not-updated"
  ),
  "tests-not-updated detects repo tests from repo_files"
)
assert(
  not has_sug(
    suggestions.local_suggestions(base_snap({ changed_files = { "README.md" }, repo_index = { tests = { "tests/run.lua" } } })),
    "tests-not-updated"
  ),
  "tests-not-updated ignores non-code changes like docs"
)

-- diagnostics-hotspot: warnings concentrated in a changed file.
local hotspot = suggestions.local_suggestions(base_snap({
  changed_files = { "a.lua" },
  diagnostics = { errors = 0, warnings = 4, info = 0, hints = 0, files = { ["a.lua"] = { warnings = 4 } } },
}))
assert(has_sug(hotspot, "diagnostics-hotspot"), "diagnostics-hotspot fires on a changed file with many warnings")
assert_eq(find_sug(hotspot, "diagnostics-hotspot").files, { "a.lua" }, "diagnostics-hotspot points at the noisy file")
assert(not has_sug(
  suggestions.local_suggestions(base_snap({
    changed_files = { "a.lua" },
    diagnostics = { errors = 0, warnings = 2, info = 0, hints = 0, files = { ["a.lua"] = { warnings = 2 } } },
  })),
  "diagnostics-hotspot"
), "diagnostics-hotspot stays quiet below the warning threshold")
assert(not has_sug(
  suggestions.local_suggestions(base_snap({
    changed_files = { "a.lua" },
    diagnostics = { errors = 0, warnings = 5, info = 0, hints = 0, files = { ["b.lua"] = { warnings = 5 } } },
  })),
  "diagnostics-hotspot"
), "diagnostics-hotspot ignores warnings in unchanged files")

-- Combined model call: one round-trip serves goal + suggestions, cached by context.
config.setup({
  storage = { enabled = false },
  model = { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x" },
  privacy = { remote_context = "full" },
})
state.data.dismissed = {}
state.data.long_term_goal = nil
state.data.long_term_goal_source = "inferred"
state.data.short_term_goal = nil
state.data.short_term_goal_source = "inferred"
suggestions.clear_reply_cache()
local model_calls = 0
local orig_complete = providers.complete
local saw_current_code = false
providers.complete = function(messages)
  local payload = vim.json.decode(messages[2].content)
  if model_calls == 0 then
    assert_eq(payload.context.current_buffer.text, nil, "combined prompt keeps current buffer text in code excerpts only")
    assert_eq(payload.context.current_buffer.cursor, nil, "combined prompt does not capture cursor position")
    for _, code in ipairs(payload.context.code or {}) do
      if code.file == "mh-current-test.lua" and code.source == "buffer" and code.text:match("line two") then
        saw_current_code = true
      end
    end
  end
  model_calls = model_calls + 1
  return '{"long_term_goal":"ship v1","short_term_goal":"add cache tests","confidence":0.9,"suggestions":[{"title":"Model idea","reason":"from model","files":[],"confidence":0.7,"next_action":"do it","action_type":"advice"}]}',
    nil
end
local combined_out = suggestions.generate({ mode = "suggest" })
assert_eq(model_calls, 1, "combined generate makes exactly one model call")
assert(saw_current_code, "combined prompt includes unsaved current buffer code excerpt")
assert_eq(state.data.long_term_goal, "ship v1", "combined reply updates long-term goal")
assert_eq(state.data.short_term_goal, "add cache tests", "combined reply updates short-term goal")
local has_model_item = false
for _, s in ipairs(combined_out) do
  if s.title == "Model idea" then
    has_model_item = true
  end
end
assert(has_model_item, "combined reply suggestions merged into output")
suggestions.generate({ mode = "suggest" })
assert_eq(model_calls, 1, "unchanged context reuses cached model reply")
assert_eq(state.data.long_term_goal, "ship v1", "cache hit still applies the model goal")
suggestions.generate({ mode = "plan" })
assert_eq(model_calls, 2, "different mode busts the reply cache")
suggestions.clear_reply_cache()
suggestions.generate({ mode = "plan" })
assert_eq(model_calls, 3, "clearing the cache forces a fresh model call")

-- Loosened cache key: editor noise must not bust the cache, feedback must.
table.insert(state.data.recent_edits, 1, { file = "cache-noise.lua", line = "local noise = 1", time = os.time() })
suggestions.generate({ mode = "plan" })
assert_eq(model_calls, 3, "recent-edit noise does not bust the reply cache")
table.remove(state.data.recent_edits, 1)
state.feedback("cache-bust", "dismissed", "Cache bust idea")
suggestions.generate({ mode = "plan" })
assert_eq(model_calls, 4, "new feedback busts the reply cache")

state.data.feedback = {}
state.data.feedback_log = {}
state.data.dismissed = {}
providers.complete = orig_complete
config.setup({ storage = { enabled = false } })

-- Plugin compatibility: yazi.nvim restores focus to the launch window and
-- :edit's the picked file there; zellij-nav.nvim navigates with wincmd.
-- The sidebar must survive foreign :edit, and file/preview windows must never
-- be floats or trap wincmd focus.
config.setup({ proactivity = "passive", storage = { enabled = false } })
state.data.root = vim.fn.getcwd()
state.set_suggestions({
  schema.suggestion({ id = "compat-one", title = "Compat suggestion", files = { "lua/master-hand/ui.lua" }, next_action = "open" }),
})
ui.close()
vim.cmd("only")
vim.cmd("enew")
local compat_editor_win = vim.api.nvim_get_current_win()
local compat_file = vim.fn.tempname() .. ".lua"
vim.fn.writefile({ "return 1" }, compat_file)
ui.open()
vim.api.nvim_set_current_win(ui.win)
vim.cmd("edit " .. vim.fn.fnameescape(compat_file)) -- what yazi.nvim's opener does in prev_win
assert(
  vim.wait(2000, function()
    return ui.is_open() and ui.buf and vim.api.nvim_buf_is_valid(ui.buf) and vim.api.nvim_win_get_buf(ui.win) == ui.buf
  end),
  "sidebar reclaims its window after a foreign :edit (yazi.nvim open flow)"
)
assert_eq(vim.bo[vim.api.nvim_win_get_buf(ui.win)].filetype, "masterhand", "reclaimed sidebar window shows the sidebar buffer")
local compat_cur = vim.api.nvim_get_current_win()
assert(compat_cur ~= ui.win, "picked file window has focus after reclaim")
assert_eq(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(compat_cur)), compat_file, "picked file lands in a normal window")
local reclaimed_maps = {}
for _, m in ipairs(vim.api.nvim_buf_get_keymap(ui.buf, "n")) do
  reclaimed_maps[m.lhs] = true
end
assert(reclaimed_maps["q"] and reclaimed_maps["a"], "recreated sidebar buffer keeps its buffer-local keymaps")

-- o / open file must skip floating windows (yazi float, preview) as targets.
local compat_float_buf = vim.api.nvim_create_buf(false, true)
local compat_float_win = vim.api.nvim_open_win(compat_float_buf, true, { relative = "editor", row = 1, col = 1, width = 20, height = 5 })
vim.api.nvim_set_current_win(ui.win) -- previous window is now the float
ui.select_next()
ui.open_selected_file()
local compat_opened = vim.api.nvim_get_current_win()
assert(compat_opened ~= compat_float_win, "suggestion file does not open inside a floating window")
assert_eq(vim.api.nvim_win_get_config(compat_opened).relative, "", "suggestion file opens in a normal window")
assert(vim.api.nvim_buf_get_name(0):match("lua/master%-hand/ui%.lua$"), "suggestion file opened")

-- show_text from a floating window escapes to a normal window first.
vim.api.nvim_set_current_win(compat_float_win)
ui.show_text("Master Hand Compat Answer", "answer body")
assert_eq(vim.api.nvim_win_get_config(vim.api.nvim_get_current_win()).relative, "", "show_text never splits a floating window")
pcall(vim.api.nvim_win_close, compat_float_win, true)

-- Preview float stays out of wincmd navigation (zellij-nav.nvim uses wincmd).
vim.api.nvim_set_current_win(ui.win)
ui.select_next()
ui.preview_selected()
assert(ui.preview_win and vim.api.nvim_win_is_valid(ui.preview_win), "compat preview opens")
assert_eq(vim.api.nvim_win_get_config(ui.preview_win).focusable, false, "preview float is not focusable")
ui.preview_selected()
ui.close()
vim.fn.delete(compat_file)

-- Special-buftype buffers (yazi terminal float, quickfix) stay out of context.
local compat_special = vim.api.nvim_create_buf(false, true)
vim.bo[compat_special].buftype = "nofile"
vim.api.nvim_buf_set_name(compat_special, vim.fn.getcwd() .. "/mh-fake-yazi")
vim.api.nvim_set_current_buf(compat_special)
local compat_snap = require("master-hand.context").snapshot({ quick = true })
assert(not vim.tbl_contains(compat_snap.open_buffers, "mh-fake-yazi"), "special-buftype buffers stay out of open_buffers context")
assert_eq(compat_snap.current_buffer, nil, "special-buftype current buffer is not captured")
config.setup({ storage = { enabled = false } })

require("tests.test_security").run()
require("tests.test_privacy").run()
require("tests.test_docs").run(assert_eq)
require("tests.test_perf").run()
require("tests.test_async").run()
require("tests.test_usability").run(assert_eq)

print("master-hand tests ok")
