-- Suggestion generation: local heuristics first, optional model suggestions second.
local context = require("master-hand.context")
local state = require("master-hand.state")
local schema = require("master-hand.schema")
local prompts = require("master-hand.prompts")
local providers = require("master-hand.providers")
local config = require("master-hand.config")
local path = require("master-hand.path")

local M = {}

local function item(id, title, reason, files, confidence, next_action, action_type, extra)
  extra = extra or {}
  extra.id, extra.title, extra.reason, extra.files = id, title, reason, files or {}
  extra.confidence, extra.next_action, extra.action_type = confidence, next_action, action_type or "advice"
  return schema.suggestion(extra)
end

-- Pure snapshot predicates shared by the heuristics below. No process/fs/network.
local code_ext = {
  lua = true,
  js = true,
  jsx = true,
  ts = true,
  tsx = true,
  py = true,
  rb = true,
  go = true,
  rs = true,
  c = true,
  h = true,
  cpp = true,
  hpp = true,
  cc = true,
  java = true,
  kt = true,
  swift = true,
  php = true,
  sh = true,
  bash = true,
  vim = true,
}

-- Mirror the index.lua test-path matcher so "has tests" here matches repo_index.tests.
local function looks_like_test(file)
  return file:match("^tests?/") or file:match("/tests?/") or file:match("[_%.%-]test%.") or file:match("[_%.%-]spec%.")
end
local function is_code_file(file)
  return code_ext[(file:match("%.([%w_%-]+)$") or ""):lower()] == true
end

-- Porcelain v1 unmerged states: any side is U, plus AA (both added) and DD (both deleted).
local function conflicted_files(snap)
  local files = {}
  for _, c in ipairs(snap.changed or {}) do
    local st = c.status or ""
    if st:find("U", 1, true) or st == "AA" or st == "DD" then
      table.insert(files, c.file)
    end
  end
  return files
end

local function has_conflict_markers(diff)
  return diff ~= nil and diff ~= "" and (diff:find("<<<<<<<", 1, true) ~= nil or diff:find(">>>>>>>", 1, true) ~= nil)
end

local function repo_has_tests(snap)
  if #((snap.repo_index or {}).tests or {}) > 0 then
    return true
  end
  for _, f in ipairs(snap.repo_files or {}) do
    if looks_like_test(f) then
      return true
    end
  end
  return false
end

local function current_files(snap)
  local file = snap.current_buffer and snap.current_buffer.file
  return file and { file } or {}
end

-- Cheap local suggestions. These must work even when no model is configured.
local function heuristic(snap)
  local out = {}
  local conflicts = conflicted_files(snap)
  if #conflicts > 0 or has_conflict_markers(snap.diff) then
    table.insert(
      out,
      item(
        "merge-conflict",
        "Resolve merge conflicts first",
        "Repository is mid-merge: "
          .. (#conflicts > 0 and (#conflicts .. " unmerged file(s) in git status") or "conflict markers present in the diff")
          .. "; other work will build on a broken tree.",
        #conflicts > 0 and conflicts or snap.changed_files,
        0.9,
        "Resolve the conflict markers, then git add the files and finish the merge before anything else.",
        "advice"
      )
    )
  end
  if snap.short_term_goal and snap.short_term_goal ~= "" then
    table.insert(
      out,
      item(
        "goal-plan",
        "Use steered next step",
        "Next step (short-term) is "
          .. (snap.short_term_goal_source or "inferred")
          .. "; direction (long-term) is "
          .. (snap.long_term_goal or "unspecified")
          .. ".",
        #snap.changed_files > 0 and snap.changed_files or current_files(snap),
        0.82,
        "Review current buffer and related search hits for: " .. table.concat({ snap.short_term_goal, snap.long_term_goal or "" }, " "),
        "advice"
      )
    )
  end
  if snap.related and #snap.related > 0 then
    local files, seen = {}, {}
    for _, hit in ipairs(snap.related) do
      if not seen[hit.file] then
        seen[hit.file] = true
        table.insert(files, hit.file)
      end
    end
    table.insert(
      out,
      item(
        "related-files",
        "Review related files",
        "Goal terms appear in these files; they may need coordinated changes.",
        files,
        0.78,
        "Open :MHContext and inspect related hits before editing.",
        "advice"
      )
    )
  end
  if snap.diagnostics.errors > 0 then
    table.insert(
      out,
      item(
        "diagnostics-errors",
        "Resolve current diagnostics before broad changes",
        "Errors can hide regressions from recent edits.",
        snap.open_buffers,
        0.88,
        "Open diagnostics list and fix highest-severity errors first.",
        "advice"
      )
    )
  end
  if #snap.changed_files > 0 then
    table.insert(
      out,
      item(
        "review-git-diff",
        "Review coordinated changes",
        "Git diff has modified files; tests/docs/config may need sync.",
        snap.changed_files,
        0.76,
        "Inspect git diff and list related files that may need changes.",
        "advice"
      )
    )
  end
  if #snap.recent_edits > 0 and #snap.changed_files == 0 then
    table.insert(
      out,
      item(
        "save-or-check-edits",
        "Recent buffer edits not reflected in git diff",
        "Unsaved buffers may make repository context stale.",
        { snap.recent_edits[1].file },
        0.7,
        "Save buffers or refresh suggestions after editing.",
        "advice"
      )
    )
  end

  local diff_bytes = #(snap.diff or "")
  local max_diff = (config.get().context or {}).max_diff_bytes or 24000
  if diff_bytes >= math.floor(max_diff * 0.9) or #snap.changed_files >= 12 then
    table.insert(
      out,
      item(
        "oversized-diff",
        "Commit in reviewable slices",
        string.format(
          "Uncommitted change is large: %d files, ~%d diff bytes; big diffs are hard to review and revert.",
          #snap.changed_files,
          diff_bytes
        ),
        snap.changed_files,
        0.6,
        "Stage and commit related changes as smaller, self-contained commits.",
        "advice"
      )
    )
  end

  if repo_has_tests(snap) then
    local changed_source, changed_has_test = {}, false
    for _, f in ipairs(snap.changed_files or {}) do
      if looks_like_test(f) then
        changed_has_test = true
      elseif is_code_file(f) then
        table.insert(changed_source, f)
      end
    end
    if #changed_source > 0 and not changed_has_test then
      table.insert(
        out,
        item(
          "tests-not-updated",
          "Update tests with this change",
          "Source files changed but no test files, while the repo has a test suite.",
          changed_source,
          0.62,
          "Add or update tests covering the changed source before you commit.",
          "advice"
        )
      )
    end
  end

  if snap.diagnostics and snap.diagnostics.files then
    local changed_set = {}
    for _, f in ipairs(snap.changed_files or {}) do
      changed_set[f] = true
    end
    local worst_file, worst_warnings = nil, 0
    for file, counts in pairs(snap.diagnostics.files) do
      local warnings = counts.warnings or 0
      -- Deterministic tie-break (warnings desc, then path asc); pairs() order is undefined.
      if changed_set[file] and (warnings > worst_warnings or (warnings == worst_warnings and worst_file and file < worst_file)) then
        worst_file, worst_warnings = file, warnings
      end
    end
    if worst_file and worst_warnings >= 3 then
      table.insert(
        out,
        item(
          "diagnostics-hotspot",
          "Clear warnings in the changed file",
          string.format("%s carries %d warnings and is part of the current change.", worst_file, worst_warnings),
          { worst_file },
          0.6,
          "Address the concentrated warnings in this file before broadening the change.",
          "advice"
        )
      )
    end
  end

  if #out == 0 then
    table.insert(
      out,
      item(
        "no-obstacle",
        "No immediate obstacle detected",
        "No visible git changes or diagnostics.",
        current_files(snap),
        0.55,
        "Keep typing for inferred goal updates or override with :MasterHandGoal.",
        "advice"
      )
    )
  end
  return out
end
M.local_suggestions = heuristic

local function add_candidate(candidates, seen, file, origin)
  if not file or file == "" or seen[file] or path.is_ignored(file, config.get().ignore) then
    return
  end
  seen[file] = true
  table.insert(candidates, { file = file, origin = origin })
end

-- Each excerpt carries its first-wins origin so the cache key can tell stable
-- sources (buffer/changed/open/entrypoint) apart from goal-driven related hits.
local function code_context(snap)
  local opts = config.get().context
  local candidates, seen = {}, {}
  add_candidate(candidates, seen, snap.current_buffer and snap.current_buffer.file, "buffer")
  for _, file in ipairs(snap.changed_files or {}) do
    add_candidate(candidates, seen, file, "changed")
  end
  for _, file in ipairs(snap.open_buffers or {}) do
    add_candidate(candidates, seen, file, "open")
  end
  for _, hit in ipairs(snap.related or {}) do
    add_candidate(candidates, seen, hit.file, "related")
  end
  for _, file in ipairs((snap.repo_index or {}).entrypoints or {}) do
    add_candidate(candidates, seen, file, "entrypoint")
  end

  local out, emitted = {}, {}
  local current = snap.current_buffer
  if current and current.file and current.text and current.text ~= "" and not path.is_ignored(current.file, config.get().ignore) then
    table.insert(out, {
      file = current.file,
      text = current.text,
      modified = current.modified,
      truncated = current.truncated,
      source = "buffer",
      origin = "buffer",
    })
    emitted[current.file] = true
  end
  for _, candidate in ipairs(candidates) do
    if #out >= (opts.max_model_code_files or 8) then
      break
    end
    if not emitted[candidate.file] then
      local full = (snap.root or "") .. "/" .. candidate.file
      local stat = vim.uv.fs_stat(full)
      if stat and stat.type == "file" and stat.size <= (opts.max_model_file_bytes or 12000) then
        local ok, lines = pcall(vim.fn.readfile, full, "", 500)
        if ok then
          table.insert(out, { file = candidate.file, text = table.concat(lines, "\n"), origin = candidate.origin })
        end
      end
      emitted[candidate.file] = true
    end
  end
  return out
end

local function apply_model_goal(snap, content)
  if not content then
    return snap
  end
  local ok, decoded = pcall(vim.json.decode, content)
  if not ok or type(decoded) ~= "table" then
    return snap
  end
  local confidence = math.max(0, math.min(1, tonumber(decoded.confidence) or 0.5))
  if confidence < 0.45 then
    return snap
  end
  if type(decoded.long_term_goal) == "string" and vim.trim(decoded.long_term_goal) ~= "" and snap.long_term_goal_source ~= "user" then
    snap.long_term_goal = vim.trim(decoded.long_term_goal)
    snap.long_term_goal_source = "model"
  end
  if type(decoded.short_term_goal) == "string" and vim.trim(decoded.short_term_goal) ~= "" and snap.short_term_goal_source ~= "user" then
    snap.short_term_goal = vim.trim(decoded.short_term_goal)
    snap.short_term_goal_source = "model"
  elseif type(decoded.goal) == "string" and vim.trim(decoded.goal) ~= "" and snap.short_term_goal_source ~= "user" then
    snap.short_term_goal = vim.trim(decoded.goal)
    snap.short_term_goal_source = "model"
  end
  snap.goal = (snap.short_term_goal or "") .. " (steered by: " .. (snap.long_term_goal or "") .. ")"
  snap.goal_source = snap.short_term_goal_source
  state.data.goal = snap.goal
  state.data.goal_source = snap.goal_source
  state.data.short_term_goal = snap.short_term_goal
  state.data.short_term_goal_source = snap.short_term_goal_source
  state.data.long_term_goal = snap.long_term_goal
  state.data.long_term_goal_source = snap.long_term_goal_source
  return snap
end

-- Last model reply, keyed by the exact request payload: an identical request
-- would get an essentially identical reply, so auto-refreshes with unchanged
-- context reuse it instead of paying for another round-trip.
local reply_cache = { key = nil, content = nil }

local function build_request(snap)
  local request = vim.deepcopy(snap)
  request.code = code_context(request)
  if request.current_buffer then
    request.current_buffer.text = nil
  end
  -- Recent accept/dismiss/postpone reactions steer the model away from
  -- resuggesting what the user already rejected.
  request.feedback = state.recent_feedback(15)
  return request
end

-- The key covers only inputs that mark a meaningful context change: mode,
-- user-pinned goals, branch, diff, changed files, diagnostics, feedback, and
-- the on-disk code excerpts. Everything else is excluded on purpose:
-- model-inferred goals would self-invalidate the cache after every reply,
-- recent-edit timestamps move without content changing, and hashing live
-- buffer text would bust the cache on every keystroke. Unsaved typing still
-- surfaces through diagnostics changes and the next save/diff change.
local function cache_key(request, mode)
  local code = {}
  for _, entry in ipairs(request.code or {}) do
    if entry.origin == "related" then --luacheck: ignore
      -- Skip: the related set is derived from the inferred goal, which tracks
      -- the latest edited line; keying on it would bust the cache per keystroke.
    elseif entry.source == "buffer" then
      table.insert(code, { file = entry.file, live = true })
    else
      table.insert(code, { file = entry.file, hash = vim.fn.sha256(entry.text or "") })
    end
  end
  local key = {
    mode = mode or "suggest",
    root = request.root,
    branch = request.branch,
    long_term_goal = request.long_term_goal_source == "user" and request.long_term_goal or nil,
    short_term_goal = request.short_term_goal_source == "user" and request.short_term_goal or nil,
    diff = request.diff,
    changed_files = request.changed_files,
    diagnostics = request.diagnostics,
    feedback = request.feedback,
    code = code,
  }
  return vim.json.encode(key)
end

function M.clear_reply_cache()
  reply_cache.key, reply_cache.content = nil, nil
end

local function parse_provider_suggestions(content, err, model)
  if not content then
    if model.provider == "auto" then
      return {}, err
    end
    return {
      item("provider-error", "Model provider failed", err, {}, 0.3, "Check model config or continue with heuristic suggestions.", "advice"),
    },
      err
  end
  local ok, decoded = pcall(vim.json.decode, content)
  if not ok then
    return {
      item(
        "provider-parse-error",
        "Model suggestions malformed",
        "Provider did not return JSON array.",
        {},
        0.3,
        "Retry or adjust provider prompt/model.",
        "advice"
      ),
    },
      "Provider did not return JSON array"
  end
  local is_list = vim.islist or vim.tbl_islist
  if type(decoded) == "table" and not is_list(decoded) then
    if is_list(decoded.suggestions) then
      return schema.list(decoded.suggestions), nil
    end
    return {
      item(
        "provider-parse-error",
        "Model suggestions malformed",
        "Provider did not return JSON array.",
        {},
        0.3,
        "Retry or adjust provider prompt/model.",
        "advice"
      ),
    },
      "Provider did not return JSON array"
  end
  return schema.list(decoded), nil
end

local function set_filtered(items)
  local filtered = {}
  for _, s in ipairs(items) do
    if not state.data.dismissed[s.id] then
      table.insert(filtered, s)
    end
  end
  state.set_suggestions(filtered)
  return filtered
end

-- Merge one combined model reply (goal + suggestions) into fresh heuristics.
-- The goal is applied first so the re-run heuristics steer by it.
local function merge_reply(snap, content, err, model)
  local refined = apply_model_goal(snap, content)
  local out = heuristic(refined)
  local parsed, parse_err = parse_provider_suggestions(content, err, model)
  vim.list_extend(out, parsed)
  return set_filtered(out), parse_err
end

function M.generate(opts)
  opts = opts or {}
  local snap = context.snapshot({ quick = opts.skip_model == true, bufnr = opts.bufnr })
  local local_suggestions = heuristic(snap)
  local model = config.get().model or {}
  if opts.skip_model or model.provider == "none" then
    return set_filtered(local_suggestions)
  end
  local request = build_request(snap)
  local key = cache_key(request, opts.mode)
  local content, err
  if reply_cache.key == key then
    content = reply_cache.content
    state.data.last_model_error = nil
  else
    local messages, prompt_err = prompts.combined(request, opts.mode or "suggest", local_suggestions)
    if not messages then
      state.data.last_model_error = prompt_err
      return set_filtered(local_suggestions), prompt_err
    end
    content, err = providers.complete(messages)
    if content then
      reply_cache.key, reply_cache.content = key, content
      state.data.last_model_error = nil
    else
      state.data.last_model_error = err
    end
  end
  return (merge_reply(snap, content, err, model))
end

-- Fully non-blocking generation: both snapshots run through snapshot_async,
-- so this is safe on the typing-triggered debounce path (no process :wait()).
-- The quick pass surfaces local suggestions fast; the full pass then scans the
-- repo before the optional model call.
function M.generate_async(opts, cb)
  opts = opts or {}
  cb = cb or function() end
  local function current()
    return not opts.is_current or opts.is_current() == true
  end
  local function finish(...)
    if current() then
      cb(...)
    end
  end
  context.snapshot_async({ quick = true, bufnr = opts.bufnr }, function(quick_snap)
    if not current() then
      return
    end
    set_filtered(heuristic(quick_snap))

    context.snapshot_async({ quick = false, bufnr = opts.bufnr }, function(snap)
      if not current() then
        return
      end
      local local_suggestions = heuristic(snap)
      set_filtered(local_suggestions)

      local model = config.get().model or {}
      if opts.skip_model or model.provider == "none" then
        state.data.last_model_error = nil
        finish(local_suggestions)
        return
      end

      local request = build_request(snap)
      local key = cache_key(request, opts.mode)
      if reply_cache.key == key then
        state.data.last_model_error = nil
        finish(merge_reply(snap, reply_cache.content, nil, model))
        return
      end
      local messages, prompt_err = prompts.combined(request, opts.mode or "suggest", local_suggestions)
      if not messages then
        state.data.last_model_error = prompt_err
        finish(local_suggestions, prompt_err)
        return
      end
      providers.complete_async(messages, nil, function(content, err)
        if not current() then
          return
        end
        if content then
          reply_cache.key, reply_cache.content = key, content
          state.data.last_model_error = nil
        else
          state.data.last_model_error = err
        end
        finish(merge_reply(snap, content, err, model))
      end)
    end)
  end)
end

return M
