-- In-memory plugin state plus small persistable subset helpers.
local M = {}

M.data = {
  root = nil,
  goal = nil,
  goal_source = "inferred",
  long_term_goal = nil,
  long_term_goal_source = "inferred",
  short_term_goal = nil,
  short_term_goal_source = "inferred",
  recent_edits = {},
  suggestions = {},
  feedback = {},
  feedback_log = {},
  dismissed = {},
  last_dismissed = nil,
  pending_actions = {},
  last_context = nil,
  last_command = nil,
  last_model_error = nil,
  loading = false,
  loading_message = nil,
  loading_frame = 1,
  loading_started = nil,
  capabilities = {},
  seen_intro = false,
}

function M.add_edit(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return
  end
  local line = ""
  local ok, cursor = pcall(vim.api.nvim_win_get_cursor, 0)
  if ok and vim.api.nvim_get_current_buf() == bufnr then
    line = (vim.api.nvim_buf_get_lines(bufnr, cursor[1] - 1, cursor[1], false)[1] or "")
  end
  table.insert(M.data.recent_edits, 1, {
    file = name,
    line = vim.trim(line),
    time = os.time(),
  })
  while #M.data.recent_edits > 20 do
    table.remove(M.data.recent_edits)
  end
end

function M.set_suggestions(items)
  M.data.suggestions = items or {}
  -- Undo-dismiss only makes sense within the suggestion set it came from.
  M.data.last_dismissed = nil
end

function M.suggestion(index)
  index = tonumber(index)
  if not index then
    return nil
  end
  return M.data.suggestions[index]
end

function M.feedback(id, action, title)
  M.data.feedback[id] = action
  if action == "dismissed" then
    M.data.dismissed[id] = true
  end
  -- Newest first; the log keeps titles so feedback survives suggestion-list
  -- refreshes and can steer future model calls.
  table.insert(M.data.feedback_log, 1, { id = id, title = title or id, action = action, time = os.time() })
  while #M.data.feedback_log > 30 do
    table.remove(M.data.feedback_log)
  end
end

function M.drop_feedback_entry(id, action)
  for i, entry in ipairs(M.data.feedback_log) do
    if entry.id == id and entry.action == action then
      table.remove(M.data.feedback_log, i)
      return
    end
  end
end

-- Bounded, title-only view of recent feedback for model prompts.
function M.recent_feedback(n)
  local out = {}
  for i, entry in ipairs(M.data.feedback_log) do
    if i > (n or 15) then
      break
    end
    table.insert(out, { title = entry.title, action = entry.action })
  end
  return out
end

function M.restore(data)
  data = data or {}
  M.data.goal = data.goal or M.data.goal
  M.data.goal_source = data.goal_source or M.data.goal_source
  M.data.long_term_goal = data.long_term_goal or M.data.long_term_goal or M.data.goal
  M.data.long_term_goal_source = data.long_term_goal_source or M.data.long_term_goal_source or M.data.goal_source
  M.data.short_term_goal = data.short_term_goal or M.data.short_term_goal
  M.data.short_term_goal_source = data.short_term_goal_source or M.data.short_term_goal_source
  M.data.feedback = data.feedback or M.data.feedback
  M.data.feedback_log = data.feedback_log or M.data.feedback_log
  M.data.dismissed = data.dismissed or M.data.dismissed
  M.data.seen_intro = data.seen_intro or M.data.seen_intro
end

function M.persistable()
  return {
    goal = M.data.goal,
    goal_source = M.data.goal_source,
    long_term_goal = M.data.long_term_goal,
    long_term_goal_source = M.data.long_term_goal_source,
    short_term_goal = M.data.short_term_goal,
    short_term_goal_source = M.data.short_term_goal_source,
    feedback = M.data.feedback,
    feedback_log = M.data.feedback_log,
    dismissed = M.data.dismissed,
    seen_intro = M.data.seen_intro,
  }
end

return M
