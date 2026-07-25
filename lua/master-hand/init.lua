-- Public plugin API used by commands, autocmds, and sidebar actions.
local config = require("master-hand.config")
local state = require("master-hand.state")
local context = require("master-hand.context")
local suggestions = require("master-hand.suggestions")
local ui = require("master-hand.ui")
local storage = require("master-hand.storage")
local actions = require("master-hand.actions")
local diff = require("master-hand.diff")
local runner = require("master-hand.runner")
local search = require("master-hand.search")
local providers = require("master-hand.providers")
local agent = require("master-hand.agent")
local git = require("master-hand.git")
local testcmd = require("master-hand.testcmd")

local M = {}
local timer = nil
local loading_timer = nil
local loading_id = 0
local run_suggest

-- Persist only long-lived user intent/feedback, not volatile context or pending actions.
local function save_state()
  storage.save(state.persistable(), state.data.root)
end

local function refresh_suggestions()
  if ui.is_open() then
    run_suggest("suggest", vim.api.nvim_get_current_buf())
  end
end

local function stop_timer()
  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
end

local function stop_loading(id)
  if id and id ~= loading_id then
    return false
  end
  if not id then
    loading_id = loading_id + 1
  end
  if loading_timer then
    loading_timer:stop()
    loading_timer:close()
    loading_timer = nil
  end
  state.data.loading = false
  state.data.loading_message = nil
  state.data.loading_frame = 1
  state.data.loading_started = nil
  return true
end

local function start_loading(message)
  stop_loading()
  loading_id = loading_id + 1
  local id = loading_id
  state.data.loading = true
  state.data.loading_message = message or "Loading model suggestions..."
  state.data.loading_frame = 1
  state.data.loading_started = os.time()
  loading_timer = vim.uv.new_timer()
  loading_timer:start(
    80,
    80,
    vim.schedule_wrap(function()
      state.data.loading_frame = (state.data.loading_frame % 10) + 1
      if ui.is_open() then
        ui.render()
      end
    end)
  )
  return id
end

function M.cancel()
  if not state.data.loading then
    vim.notify("Master Hand has no active request")
    return false
  end
  stop_loading()
  if ui.is_open() then
    ui.render()
  end
  vim.notify("Master Hand request cancelled")
  return true
end

run_suggest = function(mode, bufnr)
  local id = start_loading(mode == "plan" and "Loading model plan..." or "Loading model suggestions...")
  suggestions.generate_async({
    mode = mode or "suggest",
    bufnr = bufnr,
    is_current = function()
      return id == loading_id
    end,
  }, function()
    if stop_loading(id) and ui.is_open() then
      ui.render()
    end
  end)
  if ui.is_open() then
    ui.render()
  end
end

local function debounce_suggest()
  local opts = config.get()
  if opts.proactivity == "passive" then
    return
  end
  stop_timer()
  timer = vim.uv.new_timer()
  timer:start(opts.suggestion_frequency_ms, 0, vim.schedule_wrap(refresh_suggestions))
end

-- Opt-in preset; each entry is { mode, lhs, <Plug> target }. Existing user
-- mappings on an lhs win: the preset never overwrites them.
local default_keymaps = {
  { "n", "<leader>mh", "<Plug>(MasterHandToggle)" },
  { "n", "<leader>ms", "<Plug>(MasterHandSuggest)" },
  { "n", "<leader>mc", "<Plug>(MasterHandCancel)" },
  { "n", "<leader>mp", "<Plug>(MasterHandPlan)" },
  { "n", "<leader>ma", "<Plug>(MasterHandAsk)" },
  { "n", "<leader>mm", "<Plug>(MasterHandPick)" },
  { "n", "<leader>mr", "<Plug>(MasterHandReview)" },
  { "n", "<leader>mt", "<Plug>(MasterHandTodo)" },
  { "x", "<leader>ma", "<Plug>(MasterHandAsk)" },
  { "x", "<leader>me", "<Plug>(MasterHandExplain)" },
}

local function setup_keymaps()
  local wanted = config.get().keymaps
  if wanted ~= true and wanted ~= "default" then
    return
  end
  for _, map in ipairs(default_keymaps) do
    local mode, lhs, rhs = map[1], map[2], map[3]
    if vim.fn.maparg(lhs, mode) == "" then
      vim.keymap.set(mode, lhs, rhs, { silent = true })
    end
  end
end

-- Editor events only refresh suggestions; they never edit files or run commands.
local function setup_autocmds()
  local group = vim.api.nvim_create_augroup("MasterHand", { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufWritePost" }, {
    group = group,
    callback = function(args)
      state.add_edit(args.buf)
      debounce_suggest()
    end,
  })
  vim.api.nvim_create_autocmd("DiagnosticChanged", { group = group, callback = debounce_suggest })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      stop_timer()
      stop_loading()
      agent.stop_all()
      save_state()
    end,
  })
end

function M.setup(opts)
  config.setup(opts)
  local root, in_git_repo = git.root()
  state.data.root = root
  state.data.capabilities = {
    git = vim.fn.executable("git") == 1,
    git_repo = in_git_repo == true,
    rg = vim.fn.executable("rg") == 1,
  }
  local loaded, missing = storage.load(state.data.root)
  -- Intro only when no state file exists; a corrupt file must not re-trigger it
  -- (or get clobbered by the immediate save below).
  local fresh = config.get().storage.enabled and missing and next(loaded or {}) == nil
  state.restore(loaded)
  if fresh then
    state.data.seen_intro = true
    save_state()
    vim.schedule(function()
      vim.notify("Master Hand ready: :MH to open, :MHAsk to ask, :checkhealth master-hand to verify setup")
    end)
  end
  setup_autocmds()
  setup_keymaps()
end

function M.open()
  -- Repeat :MH while the sidebar is open is an explicit "take me there".
  local bufnr = vim.api.nvim_get_current_buf()
  local already_open = ui.is_open()
  ui.open(already_open and { focus = true } or nil)
  if #state.data.suggestions == 0 and not state.data.loading then
    run_suggest("suggest", bufnr)
  end
end

function M.close()
  ui.close()
end

function M.toggle()
  if ui.is_open() then
    M.close()
  else
    M.open()
  end
end

function M.statusline()
  if state.data.loading then
    return "MH ..."
  end
  local count = #(state.data.suggestions or {})
  local pending = actions.count()
  if count > 0 then
    return "MH " .. tostring(count) .. (pending > 0 and (" !" .. tostring(pending)) or "")
  end
  if pending > 0 then
    return "MH !" .. tostring(pending)
  end
  return ""
end

-- Capture a bounded, numbered snippet from the current buffer for {line1, line2}.
-- Must run before any async step: the user may move the cursor or switch buffers.
function M.selection_from_range(range)
  if not range then
    return nil
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local total = vim.api.nvim_buf_line_count(bufnr)
  local start_line = math.max(1, math.min(range[1] or 1, total))
  local end_line = math.max(start_line, math.min(range[2] or start_line, total))
  local raw = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local max_bytes = config.get().context.max_file_bytes
  local numbered, bytes, truncated = {}, 0, false
  for i, line in ipairs(raw) do
    bytes = bytes + #line + 1
    if bytes > max_bytes then
      truncated = true
      break
    end
    table.insert(numbered, tostring(start_line + i - 1) .. ": " .. line)
  end
  return {
    file = vim.api.nvim_buf_get_name(bufnr),
    filetype = vim.bo[bufnr].filetype,
    start_line = start_line,
    end_line = end_line,
    truncated = truncated or nil,
    text = table.concat(numbered, "\n"),
  }
end

local function ask_with_snapshot(snap, question, id, selection)
  if id ~= loading_id then
    return
  end
  local prompts = require("master-hand.prompts")
  local messages, prompt_err = prompts.ask(snap, question, selection)
  if not messages then
    stop_loading(id)
    vim.notify("Master Hand ask failed: " .. tostring(prompt_err), vim.log.levels.ERROR)
    return
  end
  local ok, err = pcall(providers.complete_async, messages, { max_tokens = config.get().model.max_tokens }, function(content, model_err)
    if not stop_loading(id) then
      return
    end
    if ui.is_open() then
      ui.render()
    end
    if content and content ~= "" then
      local shown, show_err = pcall(ui.show_text, "Master Hand Answer", content)
      if not shown then
        vim.notify("Master Hand answer display failed: " .. tostring(show_err), vim.log.levels.ERROR)
      end
    else
      vim.notify("Master Hand ask failed: " .. tostring(model_err or "empty response"), vim.log.levels.ERROR)
    end
  end)
  if not ok then
    stop_loading(id)
    vim.notify("Master Hand ask failed: " .. tostring(err), vim.log.levels.ERROR)
  end
end

local function ask_question(question, selection)
  question = vim.trim(question or "")
  if question == "" then
    vim.notify("ask cancelled", vim.log.levels.WARN)
    return
  end
  if (config.get().model or {}).provider == "none" then
    vim.notify("model disabled (provider=none); :MHModel to pick one", vim.log.levels.ERROR)
    return
  end
  local id = start_loading("Asking model...")
  if ui.is_open() then
    ui.render()
  end
  if state.data.last_context then
    ask_with_snapshot(state.data.last_context, question, id, selection)
    return
  end
  context.snapshot_async({ quick = false }, function(snap)
    ask_with_snapshot(snap, question, id, selection)
  end)
end

local function model_disabled()
  if (config.get().model or {}).provider == "none" then
    vim.notify("model disabled (provider=none); :MHModel to pick one", vim.log.levels.ERROR)
    return true
  end
  return false
end

local function show_model_text(title, messages, loading_message, fail_prefix, after_success)
  if model_disabled() then
    return
  end
  if not messages then
    vim.notify(fail_prefix .. " blocked by privacy settings", vim.log.levels.ERROR)
    return
  end
  local id = start_loading(loading_message)
  if ui.is_open() then
    ui.render()
  end
  local ok, err = pcall(providers.complete_async, messages, { max_tokens = config.get().model.max_tokens }, function(content, model_err)
    if not stop_loading(id) then
      return
    end
    if ui.is_open() then
      ui.render()
    end
    if content and content ~= "" then
      local shown, show_err = pcall(ui.show_text, title, content)
      if not shown then
        vim.notify(fail_prefix .. " display failed: " .. tostring(show_err), vim.log.levels.ERROR)
        return
      end
      if after_success then
        after_success(content)
      end
    else
      vim.notify(fail_prefix .. " failed: " .. tostring(model_err or "empty response"), vim.log.levels.ERROR)
    end
  end)
  if not ok then
    stop_loading(id)
    vim.notify(fail_prefix .. " failed: " .. tostring(err), vim.log.levels.ERROR)
  end
end

local function yank_text(text, notify_message)
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, "+", text)
  if notify_message then
    vim.notify(notify_message)
  end
end

function M.yank_suggestion_prompt(suggestion)
  suggestion = suggestion or ui.suggestion_under_cursor()
  if not suggestion then
    vim.notify("No suggestion under cursor", vim.log.levels.WARN)
    return
  end
  yank_text(agent.prompt(suggestion), "suggestion yanked")
end

function M.ask(question, range)
  local selection = M.selection_from_range(range)
  question = vim.trim(question or "")
  if question == "" then
    vim.ui.input({ prompt = "Ask Master Hand: " }, function(input)
      ask_question(input, selection)
    end)
    return
  end
  ask_question(question, selection)
end

function M.review()
  if model_disabled() then
    return
  end
  git.diff_async(state.data.root, nil, config.get().context.max_diff_bytes, function(diff_text)
    diff_text = vim.trim(diff_text or "")
    if diff_text == "" then
      vim.notify("no uncommitted changes to review")
      return
    end
    local prompts = require("master-hand.prompts")
    local snap = vim.tbl_deep_extend("force", state.data.last_context or {}, {
      long_term_goal = state.data.long_term_goal,
      short_term_goal = state.data.short_term_goal,
    })
    show_model_text("Master Hand Review", prompts.review(snap, diff_text), "Reviewing changes...", "Master Hand review")
  end)
end

local function draft_commit_message(diff_text, staged)
  local prompts = require("master-hand.prompts")
  show_model_text(
    "Master Hand Commit Message",
    prompts.commit_message(diff_text, staged),
    "Drafting commit message...",
    "Master Hand commit message",
    function(content)
      yank_text(content)
      vim.notify("commit message drafted (yanked)")
    end
  )
end

function M.commit_msg()
  if model_disabled() then
    return
  end
  local max_bytes = config.get().context.max_diff_bytes
  git.staged_diff_async(state.data.root, max_bytes, function(staged_diff)
    staged_diff = vim.trim(staged_diff or "")
    if staged_diff ~= "" then
      draft_commit_message(staged_diff, true)
      return
    end
    git.diff_async(state.data.root, nil, max_bytes, function(diff_text)
      diff_text = vim.trim(diff_text or "")
      if diff_text == "" then
        vim.notify("nothing to describe")
        return
      end
      draft_commit_message(diff_text, false)
    end)
  end)
end

function M.explain(range)
  if model_disabled() then
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  if range then
    -- Range form explains the selected code; diagnostics inside it are optional extras.
    local selection = M.selection_from_range(range)
    local diag
    for _, d in ipairs(vim.diagnostic.get(bufnr)) do
      local lnum1 = (d.lnum or 0) + 1
      if lnum1 >= selection.start_line and lnum1 <= selection.end_line then
        diag = d
        break
      end
    end
    local meta = {
      file = selection.file,
      filetype = selection.filetype,
      start_line = selection.start_line,
      end_line = selection.end_line,
    }
    local prompts = require("master-hand.prompts")
    show_model_text("Master Hand Explain", prompts.explain(diag, selection.text, meta), "Explaining selection...", "Master Hand explain")
    return
  end
  local cursor_line0 = vim.api.nvim_win_get_cursor(0)[1] - 1
  local diagnostics = vim.diagnostic.get(bufnr, { lnum = cursor_line0 })
  if #diagnostics == 0 then
    diagnostics = vim.diagnostic.get(bufnr)
  end
  local diag = diagnostics[1]
  if not diag then
    vim.notify("no diagnostics in buffer")
    return
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  local start_line = math.max(0, (diag.lnum or cursor_line0) - 10)
  local end_line = math.min(total, (diag.lnum or cursor_line0) + 11)
  local raw = vim.api.nvim_buf_get_lines(bufnr, start_line, end_line, false)
  local numbered = {}
  for i, line in ipairs(raw) do
    table.insert(numbered, tostring(start_line + i) .. ": " .. line)
  end
  local meta = {
    file = vim.api.nvim_buf_get_name(bufnr),
    filetype = vim.bo[bufnr].filetype,
    line = (diag.lnum or cursor_line0) + 1,
    column = (diag.col or 0) + 1,
  }
  local prompts = require("master-hand.prompts")
  show_model_text(
    "Master Hand Explain",
    prompts.explain(diag, table.concat(numbered, "\n"), meta),
    "Explaining diagnostic...",
    "Master Hand explain"
  )
end

local function refresh_steered_suggestions()
  state.set_suggestions({})
  if ui.is_open() then
    run_suggest("suggest")
  else
    ui.render()
  end
end

function M.set_goal(goal)
  state.data.long_term_goal = vim.trim(goal or "")
  state.data.long_term_goal_source = state.data.long_term_goal ~= "" and "user" or "inferred"
  state.data.short_term_goal_source = state.data.short_term_goal_source == "user" and "user" or "inferred"
  save_state()
  refresh_steered_suggestions()
  vim.notify("Master Hand long-term direction set: " .. state.data.long_term_goal)
end

function M.set_next(goal)
  state.data.short_term_goal = vim.trim(goal or "")
  state.data.short_term_goal_source = state.data.short_term_goal ~= "" and "user" or "inferred"
  save_state()
  refresh_steered_suggestions()
  if state.data.short_term_goal ~= "" then
    vim.notify("Master Hand short-term next step set: " .. state.data.short_term_goal)
  else
    vim.notify("Master Hand short-term next step reset to inferred")
  end
end

function M.plan()
  local bufnr = vim.api.nvim_get_current_buf()
  ui.open()
  run_suggest("plan", bufnr)
end

function M.suggest()
  local bufnr = vim.api.nvim_get_current_buf()
  ui.open()
  run_suggest("suggest", bufnr)
end

function M.model_suggest()
  M.suggest()
end

function M.status()
  if state.data.last_context then
    vim.notify(context.summary(state.data.last_context))
  else
    vim.notify("Master Hand has no cached context yet; run :MHSuggest to refresh.")
  end
end

function M.model(args)
  return require("master-hand.modelcmd").model(args)
end

function M.auth(args)
  return require("master-hand.modelcmd").auth(args)
end

function M.model_status()
  return require("master-hand.modelcmd").model_status()
end

function M.context()
  if state.data.last_context then
    ui.show_text("Master Hand Context", vim.inspect(state.data.last_context))
  else
    vim.notify("Master Hand has no cached context yet; run :MHSuggest to refresh.")
  end
end

function M.index()
  if state.data.last_context and state.data.last_context.repo_index then
    ui.show_text("Master Hand Index", vim.inspect(state.data.last_context.repo_index))
  else
    vim.notify("Master Hand has no cached index yet; run :MHModelSuggest for full context.")
  end
end
function M.search(query)
  local hits = search.rg(state.data.root, query, config.get().context.max_search_results)
  ui.show_text("Master Hand Search", vim.inspect(hits))
end

local function quickfix_open(title, items)
  vim.fn.setqflist({}, " ", { title = title, items = items })
  pcall(vim.cmd, "copen")
end

local function root_file(root, file)
  if not file or file == "" or file:match("^/") then
    return file
  end
  return (root or vim.uv.cwd()) .. "/" .. file
end

function M.todo()
  if vim.fn.executable("rg") ~= 1 then
    vim.notify("rg required for :MHTodo", vim.log.levels.WARN)
    return
  end
  local root = state.data.root or vim.uv.cwd()
  search.rg_matches_async(root, "TODO|FIXME|HACK|XXX", config.get().context.max_search_results, function(matches)
    if #matches == 0 then
      vim.notify("no TODO/FIXME/HACK/XXX found")
      return
    end
    local items = {}
    for _, hit in ipairs(matches) do
      table.insert(items, {
        filename = root_file(root, hit.file),
        lnum = hit.lnum or 1,
        col = hit.col or 1,
        text = hit.text or "",
      })
    end
    quickfix_open("Master Hand TODOs", items)
  end)
end

function M.changed()
  local root = state.data.root or vim.uv.cwd()
  git.changed_files_async(root, function(files)
    if #(files or {}) == 0 then
      vim.notify("working tree clean")
      return
    end
    local items = {}
    for _, item in ipairs(files) do
      table.insert(items, {
        filename = root_file(root, item.file),
        lnum = 1,
        text = vim.trim(item.status or ""),
      })
    end
    quickfix_open("Master Hand Changed", items)
  end)
end

function M.test()
  local argv, err = testcmd.infer(state.data.root or vim.uv.cwd())
  if not argv then
    vim.notify(err or "no test setup detected", vim.log.levels.WARN)
    return
  end
  M.run_command(argv)
end

local function feedback_label(id)
  for _, s in ipairs(state.data.suggestions or {}) do
    if s.id == id then
      return s.title or id
    end
  end
  local last = state.data.last_dismissed
  if last and last.suggestion and last.suggestion.id == id then
    return last.suggestion.title or id
  end
  return id
end

function M.history()
  local log = state.data.feedback_log or {}
  local feedback = state.data.feedback or {}
  local edits = state.data.recent_edits or {}
  if #log == 0 and next(feedback) == nil and #edits == 0 then
    vim.notify("no history yet")
    return
  end

  local lines = { "Feedback" }
  local counts = { accepted = 0, dismissed = 0, postponed = 0 }
  if #log > 0 then
    for _, entry in ipairs(log) do
      if counts[entry.action] ~= nil then
        counts[entry.action] = counts[entry.action] + 1
      end
      local when = entry.time and os.date("%m-%d %H:%M", entry.time) or "??"
      table.insert(lines, string.format("%s  %s  %s", when, entry.action, entry.title or entry.id))
    end
  else
    -- Legacy state files carry only the id->action map, without titles/order.
    local ids = vim.tbl_keys(feedback)
    table.sort(ids)
    for _, id in ipairs(ids) do
      local action = feedback[id]
      if counts[action] ~= nil then
        counts[action] = counts[action] + 1
      end
      table.insert(lines, string.format("%s  %s", action, feedback_label(id)))
    end
  end
  local total = counts.accepted + counts.dismissed + counts.postponed
  local rate = total > 0 and string.format(" | accept rate %d%%", math.floor(counts.accepted / total * 100 + 0.5)) or ""
  table.insert(
    lines,
    string.format("summary: accepted=%d dismissed=%d postponed=%d%s", counts.accepted, counts.dismissed, counts.postponed, rate)
  )
  table.insert(lines, "")
  table.insert(lines, "Recent edits")
  for _, edit in ipairs(edits) do
    local when = edit.time and os.date("%H:%M", edit.time) or "??:??"
    table.insert(lines, string.format("%s  %s  %s", when, edit.file or "", edit.line or ""))
  end
  ui.show_text("Master Hand History", table.concat(lines, "\n"))
end

function M.sync()
  agent.sync()
  ui.render()
  vim.notify("Master Hand checked external file changes")
end

function M.reset(what)
  what = vim.trim(what or "")
  if what == "" then
    what = "all"
  end
  local valid = { goals = true, suggestions = true, all = true }
  if not valid[what] then
    vim.notify("Master Hand reset expects one of: goals, suggestions, all", vim.log.levels.WARN)
    return
  end
  if what == "goals" or what == "all" then
    state.data.goal = nil
    state.data.goal_source = "inferred"
    state.data.long_term_goal = nil
    state.data.long_term_goal_source = "inferred"
    state.data.short_term_goal = nil
    state.data.short_term_goal_source = "inferred"
  end
  if what == "suggestions" or what == "all" then
    state.set_suggestions({})
    state.data.dismissed = {}
    state.data.last_dismissed = nil
    suggestions.clear_reply_cache()
  end
  if what == "all" then
    state.data.feedback = {}
    state.data.feedback_log = {}
  end
  save_state()
  if ui.is_open() then
    ui.render()
  end
  vim.notify("Master Hand reset " .. what)
end

local function send_suggestion(suggestion)
  state.feedback(suggestion.id, "accepted", suggestion.title)
  save_state()
  local res, err = agent.dispatch(suggestion)
  if not res then
    vim.notify("Agent handoff failed: " .. tostring(err), vim.log.levels.ERROR)
    ui.render()
    return
  end
  vim.notify("Sent suggestion to agent; watching files for changes")
  ui.render()
end

function M.approve_suggestion(index)
  local suggestion = state.suggestion(index) or ui.suggestion_under_cursor()
  if not suggestion then
    vim.notify("No suggestion selected", vim.log.levels.WARN)
    return
  end
  send_suggestion(suggestion)
end

function M.accept_suggestion()
  M.approve_suggestion()
end

local function apply_feedback(suggestion, action)
  if not suggestion then
    vim.notify("No suggestion under cursor", vim.log.levels.WARN)
    return false
  end
  state.feedback(suggestion.id, action, suggestion.title)
  save_state()
  if action == "dismissed" then
    for i, s in ipairs(state.data.suggestions) do
      if s.id == suggestion.id then
        state.data.last_dismissed = { suggestion = s, index = i }
        table.remove(state.data.suggestions, i)
        break
      end
    end
  end
  ui.render()
  vim.notify("Suggestion " .. action .. ": " .. suggestion.title)
  return true
end

function M.undo_dismiss()
  local last = state.data.last_dismissed
  if not (last and last.suggestion) then
    vim.notify("nothing to restore")
    return
  end
  local index = math.min(tonumber(last.index) or 1, #(state.data.suggestions or {}) + 1)
  table.insert(state.data.suggestions, index, last.suggestion)
  state.data.feedback[last.suggestion.id] = nil
  state.data.dismissed[last.suggestion.id] = nil
  state.drop_feedback_entry(last.suggestion.id, "dismissed")
  state.data.last_dismissed = nil
  save_state()
  ui.render()
  vim.notify("restored: " .. tostring(last.suggestion.title or last.suggestion.id))
end

-- One action menu shared by the sidebar <CR> key and :MHPick.
function M.suggestion_menu(suggestion)
  suggestion = suggestion or ui.suggestion_under_cursor()
  if not suggestion then
    vim.notify("No suggestion under cursor", vim.log.levels.WARN)
    return
  end
  local primary = (config.get().agent or {}).enabled and "send approved task to agent" or "accept"
  local actions_list = { primary, "open file", "view details", "yank prompt", "dismiss", "postpone" }
  vim.ui.select(actions_list, { prompt = suggestion.title or "Suggestion action" }, function(action)
    if not action then
      return
    end
    if action == primary then
      send_suggestion(suggestion)
    elseif action == "open file" then
      ui.open_selected_file(suggestion)
    elseif action == "view details" then
      ui.show_text(suggestion.title, vim.inspect(suggestion))
    elseif action == "yank prompt" then
      M.yank_suggestion_prompt(suggestion)
    elseif action == "dismiss" then
      apply_feedback(suggestion, "dismissed")
    elseif action == "postpone" then
      apply_feedback(suggestion, "postponed")
    end
  end)
end

function M.pick()
  if #(state.data.suggestions or {}) == 0 then
    vim.notify("no suggestions; run :MHSuggest")
    return
  end
  vim.ui.select(state.data.suggestions, {
    prompt = "Master Hand suggestion",
    format_item = function(s)
      return string.format("%s (%.2f)", s.title or "untitled", s.confidence or 0)
    end,
  }, function(choice)
    if choice then
      M.suggestion_menu(choice)
    end
  end)
end

function M.prepare_diff(request)
  local patch, err = diff.prepare(request)
  if not patch then
    vim.notify("Diff prepare failed: " .. tostring(err), vim.log.levels.ERROR)
    return
  end
  local action = actions.create({ type = "proposed_edit", title = "Proposed diff", diff = patch, root = state.data.root })
  ui.show_text("Master Hand Diff " .. action.id, patch)
  ui.render()
end

-- Apply approved actions. This is the only path that executes commands or applies diffs.
function M.approve(id)
  id = id and id ~= "" and id or nil
  local action = id and actions.get(id) or actions.list()[1]
  if not action then
    vim.notify("No pending action", vim.log.levels.WARN)
    return
  end
  if action.type == "proposed_edit" then
    local ok, err = diff.apply(action.root, action.diff)
    if not ok then
      vim.notify("Apply failed: " .. tostring(err), vim.log.levels.ERROR)
      ui.render()
      return
    end
    actions.approve(action.id)
    vim.notify("Applied " .. action.id, vim.log.levels.INFO)
  elseif action.type == "command" then
    local res, err = runner.run(state.data.root, action.argv)
    if not res then
      vim.notify("Command failed: " .. tostring(err), vim.log.levels.ERROR)
      ui.render()
      return
    end
    actions.approve(action.id)
    state.data.last_command = res
    ui.show_text("Master Hand Command Output", table.concat({ "$ " .. table.concat(res.argv, " "), "", res.stdout, res.stderr }, "\n"))
  end
  ui.render()
end

function M.reject(id)
  local action = actions.reject(id)
  vim.notify(action and ("Rejected " .. id) or "No such action")
end

function M.pending()
  ui.open()
end

local function command_risk(argv)
  local interpreters = { python = true, lua = true, nvim = true, sh = true, bash = true, zsh = true, fish = true }
  if interpreters[argv[1]] then
    return "interpreter"
  end
  return nil
end

function M.run_command(args)
  local argv, err = runner.validate(args)
  if not argv then
    vim.notify("Command rejected: " .. err, vim.log.levels.ERROR)
    return
  end
  local risk = command_risk(argv)
  local action = actions.create({ type = "command", title = "Run command", argv = argv, risk = risk })
  vim.notify("Command pending approval: " .. action.id .. (risk and (" (risk: " .. risk .. ")") or ""))
  ui.render()
end

function M.feedback(action)
  local suggestion = ui.suggestion_under_cursor()
  apply_feedback(suggestion, action)
end

return M
