local M = {}

function M.run()
  local config = require("master-hand.config")
  local prompts = require("master-hand.prompts")
  local privacy = require("master-hand.privacy")
  local schema = require("master-hand.schema")

  local snap = {
    root = "/repo",
    current_buffer = { file = "secret.lua", text = "local token = 'never-send-me'" },
    diff = "-old\n+local password = 'never-send-me'",
    related = { { file = "secret.lua", text = "never-send-me" } },
    repo_index = { todos = { { file = "secret.lua", lnum = 1, text = "TODO never-send-me" } } },
  }

  config.setup({ storage = { enabled = false }, model = { provider = "openai_compatible", name = "test" } })
  assert(privacy.applies(), "OpenAI-compatible provider is remote")
  assert(privacy.status() == "metadata", "remote metadata is the default")
  local messages = assert(prompts.combined(snap, "suggest", {}))
  assert(not messages[2].content:find("never%-send%-me"), "metadata mode excludes repository content")

  config.setup({
    storage = { enabled = false },
    model = { provider = "openai_compatible", name = "test" },
    privacy = { remote_context = "full" },
  })
  messages = assert(prompts.combined(snap, "suggest", {}))
  assert(messages[2].content:find("never%-send%-me"), "full mode retains repository content")

  config.setup({
    storage = { enabled = false },
    model = { provider = "openai_compatible", name = "test" },
    privacy = { remote_context = "disabled" },
  })
  local blocked, err = prompts.combined(snap, "suggest", {})
  assert(not blocked and err:find("disabled", 1, true), "disabled mode blocks remote requests")

  local command = schema.suggestion({ title = "Run focused test", action_type = "command", command = { "nvim", "--version" } })
  assert(vim.deep_equal(command.command, { "nvim", "--version" }), "command suggestion preserves only argv data")
  local edit = schema.suggestion({ title = "Add coverage", action_type = "proposed_edit", diff_request = "add a regression test" })
  assert(edit.diff_request == "add a regression test", "proposed edit preserves its handoff request")

  config.setup({ storage = { enabled = false } })
end

return M
