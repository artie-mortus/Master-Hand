-- Prompt builders for model-backed suggestions and proposed diffs.
local redact = require("master-hand.redact")
local privacy = require("master-hand.privacy")
local M = {}

local function payload(value)
  local filtered, err = privacy.payload(value)
  if not filtered then
    return nil, err
  end
  return redact.json(filtered)
end

local function first_n(list, n)
  local out = {}
  for i, item in ipairs(list or {}) do
    if i > n then
      break
    end
    out[i] = item
  end
  return out
end

local function ask_context(snap)
  snap = snap or {}
  return {
    root = snap.root,
    branch = snap.branch,
    short_term_goal = snap.short_term_goal or snap.goal,
    short_term_goal_source = snap.short_term_goal_source or snap.goal_source,
    long_term_goal = snap.long_term_goal,
    long_term_goal_source = snap.long_term_goal_source,
    open_buffers = first_n(snap.open_buffers, 12),
    current_buffer = snap.current_buffer,
    changed_files = first_n(snap.changed_files, 24),
    diagnostics = snap.diagnostics,
    git_status = snap.git_status,
    diff = snap.diff,
    repo_files = first_n(snap.repo_files, 80),
    repo_index = snap.repo_index,
    related = first_n(snap.related, 24),
    symbols = first_n(snap.symbols, 40),
  }
end

local function state_goal(snap, kind)
  snap = snap or {}
  if kind == "long" then
    return snap.long_term_goal or snap.goal
  end
  return snap.short_term_goal or snap.goal
end

-- One call covers goal inference and suggestions; keeping them separate would
-- send the same repo context and code excerpts to the model twice per refresh.
function M.combined(snap, mode, local_suggestions)
  local encoded, err = payload({ mode = mode or "suggest", context = snap, local_suggestions = local_suggestions or {} })
  if not encoded then
    return nil, err
  end
  return {
    {
      role = "system",
      content = "You are Master Hand, a Neovim coding assistant. Do two things in one reply. First, infer steering intent, not a hard goal: maintain long_term_goal as the user/project direction and short_term_goal as the immediate repo-aware next objective informed by long_term_goal; if either goal's source is user, preserve it exactly and infer only the missing/non-user side. Second, review local_suggestions, then inspect the provided repo context and code excerpts, and produce refined suggestions steered by short_term_goal and long_term_goal; only deviate for safety/correctness. context.feedback lists the user's recent reactions to earlier suggestions: never repeat a dismissed suggestion or a close variant of it, deprioritize postponed ones, and prefer directions similar to accepted ones. Return only a JSON object with keys long_term_goal, short_term_goal, confidence, and suggestions, where suggestions is an array of objects with title, reason, files, confidence, next_action, action_type, command, and diff_request. For action_type command, command must be an argv array of strings. For action_type proposed_edit, diff_request must describe the requested patch. Act as an assistant: never claim to edit files or run commands directly; use proposed_edit or command only as suggestions requiring approval.",
    },
    { role = "user", content = encoded },
  }
end

function M.ask(snap, question, selection)
  local encoded, err = payload({ question = question, selection = selection, context = ask_context(snap) })
  if not encoded then
    return nil, err
  end
  return {
    {
      role = "system",
      content = "You are Master Hand, a read-only repo assistant inside Neovim. Answer concisely using the provided bounded repository context. When a code selection is included, focus the answer on it. Cite files by repo-relative path when relevant. Do not propose diffs or commands unless the user explicitly asks for them. Never claim you edited files or ran commands.",
    },
    { role = "user", content = encoded },
  }
end

function M.review(snap, diff_text)
  local encoded, err =
    payload({ goal = { long_term = state_goal(snap, "long"), short_term = state_goal(snap, "short") }, diff = diff_text })
  if not encoded then
    return nil, err
  end
  return {
    {
      role = "system",
      content = "You are a read-only reviewer. Find bugs, risks, and missing tests in this diff. Return one finding per line in the form `file:line: severity: problem. fix.` No praise. Do not propose applying changes.",
    },
    {
      role = "user",
      content = encoded,
    },
  }
end

function M.commit_message(diff_text, staged)
  local encoded, err = payload({ staged = staged == true, diff = diff_text })
  if not encoded then
    return nil, err
  end
  return {
    {
      role = "system",
      content = "Write ONE conventional commit message for this diff. Subject imperative <=72 chars, optional wrapped body explaining why. Return only the message text, no fences, no commentary.",
    },
    { role = "user", content = encoded },
  }
end

function M.explain(diag, snippet, meta)
  local system
  if diag then
    system = "Explain this diagnostic concisely: what it means, likely cause, how to fix. Read-only; do not claim to have edited anything."
  else
    system =
      "Explain this code snippet concisely: what it does, anything surprising, and likely pitfalls. Read-only; do not claim to have edited anything."
  end
  local encoded, err = payload({ diagnostic = diag, snippet = snippet, meta = meta })
  if not encoded then
    return nil, err
  end
  return {
    { role = "system", content = system },
    { role = "user", content = encoded },
  }
end

function M.diff(snap, request)
  local encoded, err = payload({ context = snap, request = request })
  if not encoded then
    return nil, err
  end
  return {
    { role = "system", content = "Return only a unified diff. Do not explain. Modify only repo-relative paths." },
    { role = "user", content = encoded },
  }
end

return M
