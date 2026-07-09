local M = {}

function M.run()
  local config = require("master-hand.config")
  local prompts = require("master-hand.prompts")
  local privacy = require("master-hand.privacy")
  local schema = require("master-hand.schema")
  local cli = require("master-hand.providers.cli")
  local transport = require("master-hand.providers.transport")
  local state = require("master-hand.state")

  local snap = {
    root = "/repo",
    current_buffer = { file = "secret.lua", text = "local token = 'never-send-me'" },
    diff = "-old\n+local password = 'never-send-me'",
    related = { { file = "secret.lua", text = "never-send-me" } },
    repo_index = { todos = { { file = "secret.lua", lnum = 1, text = "TODO never-send-me" } } },
  }

  config.setup({ storage = { enabled = false }, model = { provider = "openai_compatible", name = "test" } })
  assert(privacy.applies(), "OpenAI-compatible provider is remote")
  assert(privacy.status() == "full", "remote full context is the assistant default")
  local messages = assert(prompts.combined(snap, "suggest", {}))
  assert(messages[2].content:find("never%-send%-me"), "full mode retains repository content")

  config.setup({
    storage = { enabled = false },
    model = { provider = "openai_compatible", name = "test" },
    privacy = { remote_context = "metadata" },
  })
  messages = assert(prompts.combined(snap, "suggest", {}))
  assert(not messages[2].content:find("never%-send%-me"), "metadata mode excludes repository content")

  config.setup({
    storage = { enabled = false },
    model = { provider = "openai_compatible", name = "test" },
    privacy = { remote_context = "disabled" },
  })
  local blocked, err = prompts.combined(snap, "suggest", {})
  assert(not blocked and err:find("disabled", 1, true), "disabled mode blocks remote requests")

  local original_spawn, captured = transport.spawn, nil
  transport.spawn = function(argv, opts)
    captured = { argv = argv, opts = opts }
    return {
      wait = function()
        return { code = 0, stdout = "[]", stderr = "" }
      end,
    }
  end
  local original_root = state.data.root
  state.data.root = "/repo"
  assert(cli.complete({ provider = "codex", timeout_ms = 1000 }, { { role = "user", content = "suggest" } }))
  transport.spawn = original_spawn
  state.data.root = original_root
  assert(
    vim.tbl_contains(captured.argv, "read-only") and vim.tbl_contains(captured.argv, "--ephemeral"),
    "Codex suggestion calls are read-only and ephemeral"
  )
  assert(captured.opts.cwd == "/repo", "Codex suggestion calls run in the repository root")

  local command = schema.suggestion({ title = "Run focused test", action_type = "command", command = { "nvim", "--version" } })
  assert(vim.deep_equal(command.command, { "nvim", "--version" }), "command suggestion preserves only argv data")
  local edit = schema.suggestion({ title = "Add coverage", action_type = "proposed_edit", diff_request = "add a regression test" })
  assert(edit.diff_request == "add a regression test", "proposed edit preserves its handoff request")

  config.setup({ storage = { enabled = false } })
end

return M
