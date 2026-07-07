local M = {}

function M.run()
  local prompts = require("master-hand.prompts")
  local redact = require("master-hand.redact")

  local raw = "SECRET_TOKEN=hunter2\napi_key=sk-super-secret\nghp_abcdef123456"
  local cleaned = redact.text(raw)
  assert(not cleaned:find("hunter2", 1, true), "redact removes token values")
  assert(not cleaned:find("sk-super-secret", 1, true), "redact removes sk tokens")
  assert(not cleaned:find("ghp_abcdef", 1, true), "redact removes GitHub tokens")

  local messages = prompts.ask({ current_buffer = { file = "x.lua", text = raw }, diff = raw }, "where is secret?", { text = raw })
  local payload = messages[2].content
  assert(not payload:find("hunter2", 1, true), "prompt payload redacts env-style secret")
  assert(not payload:find("sk-super-secret", 1, true), "prompt payload redacts sk token")
  assert(not payload:find("ghp_abcdef", 1, true), "prompt payload redacts GitHub token")
end

return M
