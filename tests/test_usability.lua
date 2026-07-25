-- Usability surface: :MH subcommand dispatch, keymap preset, elapsed spinner,
-- and feedback memory riding the model request. Separate chunk keeps run.lua
-- under LuaJIT's 200-local main-function limit.
local M = {}

function M.run(assert_eq)
  local config = require("master-hand.config")
  local state = require("master-hand.state")
  local schema = require("master-hand.schema")
  local ui = require("master-hand.ui")
  local suggestions = require("master-hand.suggestions")
  local providers = require("master-hand.providers")
  local completion = require("master-hand.complete")
  local mh = require("master-hand")

  -- :MH subcommand dispatch: one consolidated command routing to the long forms.
  config.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "none" } })
  vim.cmd("MH model ollama sub-test-model")
  assert_eq(config.get().model.provider, "ollama", ":MH model routes to :MHModel")
  assert_eq(config.get().model.name, "sub-test-model", ":MH model passes its arguments through")
  vim.cmd("MH goal Ship subcommands")
  assert_eq(state.data.long_term_goal, "Ship subcommands", ":MH goal sets the long-term goal")
  state.set_suggestions({ schema.suggestion({ title = "Sub smoke" }) })
  vim.cmd("MH toggle")
  assert(ui.is_open(), ":MH toggle opens the sidebar")
  vim.cmd("MH toggle")
  assert(not ui.is_open(), ":MH toggle closes the sidebar")
  local sub_unknown_ok, sub_unknown_err = pcall(vim.cmd, "MH bogus")
  assert(sub_unknown_ok, ":MH unknown subcommand notifies instead of throwing: " .. tostring(sub_unknown_err))
  assert_eq(vim.fn.getcompletion("MH revi", "cmdline"), { "review" }, ":MH completes subcommand names")
  completion.set_ollama_cache({ "qwen3-coder:latest", "llama3:latest" })
  assert_eq(
    vim.fn.getcompletion("MH model ollama qw", "cmdline"),
    { "qwen3-coder:latest" },
    ":MH model delegates provider/model completion"
  )

  -- Keymap preset: opt-in, never clobbers existing user mappings.
  vim.keymap.set("n", "<leader>mh", ":echo 'mine'<CR>")
  mh.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "none" }, keymaps = "default" })
  assert(vim.fn.maparg("<leader>ms", "n"):match("MasterHandSuggest"), "keymaps preset installs <leader>ms")
  assert(vim.fn.maparg("<leader>me", "x"):match("MasterHandExplain"), "keymaps preset installs visual explain")
  assert(not vim.fn.maparg("<leader>mh", "n"):match("MasterHandToggle"), "keymaps preset keeps existing user mapping")
  mh.setup({ proactivity = "passive", storage = { enabled = false }, model = { provider = "none" } })
  for _, preset in ipairs({
    { "n", "<leader>mh" },
    { "n", "<leader>ms" },
    { "n", "<leader>mc" },
    { "n", "<leader>mp" },
    { "n", "<leader>ma" },
    { "n", "<leader>mm" },
    { "n", "<leader>mr" },
    { "n", "<leader>mt" },
    { "x", "<leader>ma" },
    { "x", "<leader>me" },
  }) do
    pcall(vim.keymap.del, preset[1], preset[2])
  end

  -- Spinner shows elapsed time for long model calls.
  state.data.loading = true
  state.data.loading_message = "Loading model suggestions..."
  state.data.loading_started = os.time() - 5
  ui.render()
  local spinner_layout = table.concat(vim.api.nvim_buf_get_lines(ui.buf, 0, -1, false), "\n")
  assert(spinner_layout:match("%(%d+s%)"), "loading spinner shows elapsed seconds")
  state.data.loading = false
  state.data.loading_message = nil
  state.data.loading_started = nil

  -- Feedback memory rides the model request so the model can avoid repeats.
  local original_complete = providers.complete
  config.setup({
    storage = { enabled = false },
    model = { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x" },
    privacy = { remote_context = "full" },
  })
  suggestions.clear_reply_cache()
  state.data.feedback_log = {}
  state.feedback("fb-one", "dismissed", "Rename everything")
  local fb_payload
  providers.complete = function(messages)
    fb_payload = vim.json.decode(messages[2].content)
    return "[]"
  end
  suggestions.generate({ mode = "suggest" })
  assert_eq(fb_payload.context.feedback[1].title, "Rename everything", "recent feedback titles ride the model request")
  assert_eq(fb_payload.context.feedback[1].action, "dismissed", "recent feedback actions ride the model request")
  assert_eq(state.recent_feedback(15)[1].action, "dismissed", "recent_feedback exposes the bounded log")
  providers.complete = original_complete
  suggestions.clear_reply_cache()
  state.data.feedback = {}
  state.data.feedback_log = {}
  state.data.dismissed = {}
  state.set_suggestions({})
  config.setup({ storage = { enabled = false } })
end

return M
