local M = {}

function M.run()
  local config = require("master-hand.config")
  local state = require("master-hand.state")
  local suggestions = require("master-hand.suggestions")
  local context = require("master-hand.context")
  local providers = require("master-hand.providers")

  local original_snapshot_async = context.snapshot_async
  local original_complete_async = providers.complete_async
  config.setup({
    storage = { enabled = false },
    model = { provider = "openai_compatible", endpoint = "http://example.invalid", name = "x" },
  })
  suggestions.clear_reply_cache()
  state.data.dismissed = {}
  state.data.long_term_goal = nil
  state.data.long_term_goal_source = "inferred"
  state.data.short_term_goal = nil
  state.data.short_term_goal_source = "inferred"

  local active = true
  local provider_cb
  local finished = false
  local snap = {
    root = vim.fn.getcwd(),
    branch = "test",
    short_term_goal = "fresh local",
    short_term_goal_source = "inferred",
    long_term_goal = "safe project",
    long_term_goal_source = "inferred",
    changed_files = {},
    changed = {},
    open_buffers = {},
    recent_edits = {},
    diagnostics = { errors = 0, warnings = 0, info = 0, hints = 0, files = {} },
    diff = "",
    repo_files = { "lua/master-hand/init.lua" },
    repo_index = {},
    related = {},
    symbols = {},
  }
  context.snapshot_async = function(_, cb)
    cb(vim.deepcopy(snap))
  end
  providers.complete_async = function(_, _, cb)
    provider_cb = cb
  end

  suggestions.generate_async({
    is_current = function()
      return active
    end,
  }, function()
    finished = true
  end)
  assert(provider_cb, "async stale test reaches provider callback")
  active = false
  provider_cb(
    '{"long_term_goal":"stale long","short_term_goal":"stale short","confidence":0.9,"suggestions":[{"title":"Stale idea","reason":"old","confidence":0.8}]}'
  )
  assert(not finished, "stale provider callback does not finish current generation")
  assert(state.data.short_term_goal ~= "stale short", "stale provider callback does not overwrite goals")
  for _, s in ipairs(state.data.suggestions or {}) do
    assert(s.title ~= "Stale idea", "stale provider callback does not overwrite suggestions")
  end

  local mh = require("master-hand")
  local ui = require("master-hand.ui")
  local original_show_text = ui.show_text
  local answer_shown = false
  ui.show_text = function()
    answer_shown = true
  end
  state.data.last_context = vim.deepcopy(snap)
  mh.ask("Will this answer be cancelled?")
  assert(state.data.loading, "ask cancellation test starts loading")
  assert(mh.cancel(), "cancel stops an active ask")
  provider_cb("late answer")
  assert(not answer_shown, "cancelled ask callback cannot open an answer buffer")
  assert(not state.data.loading, "cancelled ask stays stopped after late callback")
  ui.show_text = original_show_text
  state.data.last_context = nil

  context.snapshot_async = original_snapshot_async
  providers.complete_async = original_complete_async
  config.setup({ storage = { enabled = false } })
end

return M
