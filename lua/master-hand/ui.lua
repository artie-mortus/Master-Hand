-- Sidebar and scratch-buffer UI rendering plus key mappings.
local state = require("master-hand.state")
local config = require("master-hand.config")
local context = require("master-hand.context")
local actions = require("master-hand.actions")
local auth = require("master-hand.auth")

local M = {
  win = nil,
  buf = nil,
  augroup = nil,
  ns = vim.api.nvim_create_namespace("master-hand-sidebar"),
  ns_sel = vim.api.nvim_create_namespace("master-hand-selected"),
  show_help = false,
  preview_win = nil,
  preview_buf = nil,
  preview_group = nil,
  suggestion_ranges = {},
}

local default_highlights = {
  MasterHandTitle = { link = "Title" },
  MasterHandRule = { link = "Comment" },
  MasterHandSection = { link = "Statement" },
  MasterHandContext = { link = "Comment" },
  MasterHandModel = { link = "Identifier" },
  MasterHandLoading = { link = "Special" },
  MasterHandGuidance = { link = "DiagnosticInfo" },
  MasterHandSuggestionIndex = { link = "Number" },
  MasterHandSuggestionTitle = { link = "Function" },
  MasterHandReason = { link = "Normal" },
  MasterHandMeta = { link = "Type" },
  MasterHandApproval = { link = "WarningMsg" },
  MasterHandFiles = { link = "Directory" },
  MasterHandNext = { link = "String" },
  MasterHandPending = { link = "Todo" },
  MasterHandKeys = { link = "Question" },
  MasterHandSelected = { link = "CursorLine" },
}

local function setup_highlights()
  local custom = ((config.get().ui or {}).highlights or {})
  local names = vim.tbl_keys(default_highlights)
  for name in pairs(custom) do
    if vim.startswith(name, "MasterHand") then
      table.insert(names, name)
    end
  end
  for _, name in ipairs(names) do
    local user_spec = custom[name]
    if user_spec ~= false then
      local spec = vim.deepcopy(user_spec ~= nil and user_spec or default_highlights[name] or {})
      if user_spec == nil then
        spec.default = true
      end
      pcall(vim.api.nvim_set_hl, 0, name, spec)
    end
  end
end

local function line_hl(buf, lnum, group, start_col, end_col)
  pcall(vim.api.nvim_buf_add_highlight, buf, M.ns, group, lnum, start_col or 0, end_col or -1)
end

local function apply_highlights(buf)
  setup_highlights()
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  local buf_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, line in ipairs(buf_lines) do
    local lnum = i - 1
    if i == 1 then
      line_hl(buf, lnum, "MasterHandTitle")
    elseif line:match("^─+$") then
      line_hl(buf, lnum, "MasterHandRule")
    elseif line == "Steering" or line == "Suggestions" or line == "Pending approvals" or line == "Help" then
      line_hl(buf, lnum, "MasterHandSection")
    elseif line:match("^model:") then
      line_hl(buf, lnum, "MasterHandModel")
    elseif line:match("^[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]") then
      line_hl(buf, lnum, "MasterHandLoading")
    elseif line:match("^Next move:") or line:match("^Context limited:") then
      line_hl(buf, lnum, "MasterHandGuidance")
    elseif line:match("^%d+%.") then
      local prefix = line:match("^%d+%.") or ""
      line_hl(buf, lnum, "MasterHandSuggestionIndex", 0, #prefix)
      line_hl(buf, lnum, "MasterHandSuggestionTitle", #prefix + 1, -1)
    elseif line:match("^   confidence:") then
      line_hl(buf, lnum, "MasterHandMeta")
    elseif line:match("^   approval required") then
      line_hl(buf, lnum, "MasterHandApproval")
    elseif line:match("^   files:") then
      line_hl(buf, lnum, "MasterHandFiles")
    elseif line:match("^   next:") then
      line_hl(buf, lnum, "MasterHandNext")
    elseif line:match("^%- .+%[.+%]") then
      line_hl(buf, lnum, "MasterHandPending")
    elseif line:match("^Keys:") then
      line_hl(buf, lnum, "MasterHandKeys")
    elseif line:match("^%S.* · ") or line:match("^No context") then
      line_hl(buf, lnum, "MasterHandContext")
    elseif line:match("^  next:") then
      line_hl(buf, lnum, "MasterHandNext")
    elseif line:match("^  direction:") then
      line_hl(buf, lnum, "MasterHandContext")
    elseif line:match("^   .+") then
      line_hl(buf, lnum, "MasterHandReason")
    end
  end
end

local function one_line(value)
  local text = tostring(value or "")
  return (text:gsub("%s*\n%s*", " "))
end

local function close_preview()
  if M.preview_win and pcall(vim.api.nvim_win_is_valid, M.preview_win) and vim.api.nvim_win_is_valid(M.preview_win) then
    pcall(vim.api.nvim_win_close, M.preview_win, true)
  end
  M.preview_win = nil
  M.preview_buf = nil
  M.preview_id = nil
  if M.preview_group then
    pcall(vim.api.nvim_del_augroup_by_id, M.preview_group)
    M.preview_group = nil
  end
end

function M.is_open()
  return M.win and vim.api.nvim_win_is_valid(M.win)
end

local attach_keymaps

-- A window file/answer content may open into: a real split holding a normal
-- file buffer. Excludes the sidebar itself, floating windows (yazi.nvim's
-- picker float, our preview), and special buffers (terminals, quickfix, help).
local function is_normal_window(win)
  if win == M.win or not vim.api.nvim_win_is_valid(win) then
    return false
  end
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    return false
  end
  return vim.bo[vim.api.nvim_win_get_buf(win)].buftype == ""
end

local function goto_previous_normal_window()
  local current = vim.api.nvim_get_current_win()
  pcall(vim.cmd, "wincmd p")
  local landed = vim.api.nvim_get_current_win()
  if landed ~= current and is_normal_window(landed) then
    return true
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if is_normal_window(win) then
      vim.api.nvim_set_current_win(win)
      return true
    end
  end
  return false
end

function M.guidance()
  local model = config.get().model or {}
  local model_status = auth.status(model)
  local capabilities = state.data.capabilities or {}
  if state.data.loading then
    return "Next move: :MHCancel to stop this request."
  end
  if model.provider == "none" then
    return "Next move: :MHModel to choose a model provider."
  end
  if model_status:find("auth=missing", 1, true) then
    return "Next move: :MHAuth " .. tostring(model.provider) .. " to configure credentials."
  end
  if state.data.last_model_error then
    return "Next move: :MHModelStatus to retry; use :MHAuth if credentials changed."
  end
  if capabilities.git == false then
    return "Context limited: install Git and restart Neovim."
  end
  if capabilities.git_repo == false then
    return "Context limited: open Neovim inside a Git repository."
  end
  if capabilities.rg == false then
    return "Context limited: install ripgrep and restart for related-code search."
  end
  if not state.data.last_context then
    return "Next move: :MHSuggest to build repository context."
  end
  if #(state.data.suggestions or {}) == 0 then
    return "Next move: :MHSuggest to retry or :MHGoal to steer suggestions."
  end
end

local function lines()
  -- Render from cached context; avoid blocking git/rg/index/model work during UI close/quit/render.
  local out = { "Master Hand", string.rep("─", 32) }
  if state.data.last_context then
    vim.list_extend(out, context.summary_lines(state.data.last_context))
  else
    table.insert(out, "No context yet.")
  end
  local model = config.get().model or {}
  table.insert(
    out,
    "model: "
      .. (model.provider or "?")
      .. (model.name and model.name ~= "" and (" / " .. model.name) or "")
      .. (model.detected and (" (detected: " .. model.detected .. ")") or "")
  )
  table.insert(out, "model status: " .. auth.status(model))
  local privacy = require("master-hand.privacy")
  table.insert(out, "remote context: " .. privacy.status())
  if state.data.last_model_error then
    table.insert(out, "model last error: " .. one_line(state.data.last_model_error))
  end
  if state.data.loading then
    local frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
    local elapsed = state.data.loading_started and (os.time() - state.data.loading_started) or 0
    table.insert(out, "")
    table.insert(
      out,
      (frames[state.data.loading_frame] or frames[1])
        .. " "
        .. (state.data.loading_message or "Loading...")
        .. (elapsed >= 1 and string.format(" (%ds)", elapsed) or "")
    )
  end
  local guidance = M.guidance()
  if guidance then
    table.insert(out, guidance)
  end
  table.insert(out, "")
  table.insert(out, "Steering")
  table.insert(
    out,
    "  next: "
      .. (state.data.short_term_goal or state.data.goal or "none")
      .. " ("
      .. (state.data.short_term_goal_source or state.data.goal_source or "inferred")
      .. ")"
  )
  table.insert(
    out,
    "  direction: " .. (state.data.long_term_goal or "none") .. " (" .. (state.data.long_term_goal_source or "inferred") .. ")"
  )
  table.insert(out, "")
  table.insert(out, "Suggestions")
  table.insert(out, "")
  local ranges = {}
  for i, s in ipairs(state.data.suggestions) do
    local first = #out + 1
    table.insert(out, string.format("%d. %s", i, one_line(s.title)))
    table.insert(out, "   " .. one_line(s.reason))
    table.insert(out, string.format("   confidence: %.2f | action: %s", s.confidence or 0, one_line(s.action_type)))
    if s.requires_approval then
      table.insert(out, "   approval required")
    end
    if #s.files > 0 then
      table.insert(out, "   files: " .. one_line(table.concat(s.files, ", ")))
    end
    table.insert(out, "   next: " .. one_line(s.next_action))
    table.insert(out, "")
    table.insert(ranges, { index = i, id = s.id, first = first, last = #out })
  end
  local pending = actions.list()
  if #pending > 0 then
    table.insert(out, "Pending approvals")
    for _, a in ipairs(pending) do
      local risk = a.risk and (" risk=" .. one_line(a.risk)) or ""
      table.insert(out, string.format("- %s [%s] %s%s", a.id, a.status, one_line(a.title or a.type), risk))
    end
    table.insert(out, "")
  end
  if state.data.last_command then
    table.insert(out, "Last command: exit " .. state.data.last_command.code)
    table.insert(out, "")
  end
  if M.show_help then
    table.insert(out, "Help")
    table.insert(out, "  <CR> action menu for selected suggestion")
    table.insert(out, "  <Tab>/<S-Tab> next/previous suggestion")
    table.insert(out, "  a accept/send selected suggestion")
    table.insert(out, "  d dismiss selected suggestion")
    table.insert(out, "  p postpone selected suggestion")
    table.insert(out, "  K preview selected suggestion")
    table.insert(out, "  v view selected details")
    table.insert(out, "  y yank selected suggestion prompt")
    table.insert(out, "  o open first referenced file")
    table.insert(out, "  u undo dismiss")
    table.insert(out, "  r refresh suggestions")
    table.insert(out, "  c cancel active request")
    table.insert(out, "  q close sidebar")
    table.insert(out, "  1-9 jump to suggestion")
    table.insert(out, "  ? toggle help")
    table.insert(out, "  :MHGoal set long-term direction")
    table.insert(out, "  :MHNext set short-term next step")
    table.insert(out, "  :MHAsk ask repo-aware question")
    table.insert(out, "  :MHModel choose model")
    table.insert(out, "  :MHToggle toggle sidebar")
    table.insert(out, "  :checkhealth master-hand")
    table.insert(out, "")
  end
  if (config.get().agent or {}).enabled then
    table.insert(out, "Keys: <CR> menu  Tab/S-Tab move  a approve/send  d dismiss  p postpone  K preview  r refresh  c cancel  ? help")
  else
    table.insert(out, "Keys: <CR> menu  Tab/S-Tab move  a accept  d dismiss  p postpone  K preview  r refresh  c cancel  ? help")
  end
  return out, ranges
end

local function suggestion_exists(id)
  for _, s in ipairs(state.data.suggestions or {}) do
    if s.id == id then
      return true
    end
  end
  return false
end

local function range_at(line)
  for _, r in ipairs(M.suggestion_ranges or {}) do
    if line >= r.first and line <= r.last then
      return r
    end
  end
end

-- Highlight the whole block of the suggestion under the sidebar cursor so the
-- target of a/d/p/<CR> is visible even when the sidebar is not focused.
function M.update_selection()
  if not M.buf or not vim.api.nvim_buf_is_valid(M.buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(M.buf, M.ns_sel, 0, -1)
  if not M.is_open() or vim.api.nvim_win_get_buf(M.win) ~= M.buf then
    return
  end
  local r = range_at(vim.api.nvim_win_get_cursor(M.win)[1])
  if not r then
    return
  end
  -- r.last is the blank separator line; leave it unhighlighted.
  for lnum = r.first - 1, r.last - 2 do
    pcall(vim.api.nvim_buf_set_extmark, M.buf, M.ns_sel, lnum, 0, { line_hl_group = "MasterHandSelected" })
  end
end

function M.render()
  -- Close the preview float when its suggestion left the list (refresh/reset);
  -- spinner re-renders keep it open since the id is still present.
  if M.preview_win and M.preview_id and not suggestion_exists(M.preview_id) then
    close_preview()
  end
  if not M.buf or not vim.api.nvim_buf_is_valid(M.buf) then
    M.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[M.buf].buftype = "nofile"
    vim.bo[M.buf].bufhidden = "wipe"
    vim.bo[M.buf].filetype = "masterhand"
    attach_keymaps(M.buf)
  end
  local out, ranges = lines()
  M.suggestion_ranges = ranges
  vim.bo[M.buf].modifiable = true
  vim.api.nvim_buf_set_lines(M.buf, 0, -1, false, out)
  vim.bo[M.buf].modifiable = false
  apply_highlights(M.buf)
  M.update_selection()
end

function M.sidebar_width()
  local opts = config.get().ui or {}
  local width = M.user_width or tonumber(opts.width) or 60
  local ratio = tonumber(opts.max_width_ratio) or 0.45
  if ratio > 0 then
    local max_width = math.max(20, math.floor((vim.o.columns or width) * ratio))
    width = math.min(width, max_width)
  end
  return math.max(1, width)
end

function M.apply_width()
  if not M.is_open() then
    return
  end
  vim.wo[M.win].winfixwidth = true
  local width = M.sidebar_width()
  M.applied_width = width
  if vim.api.nvim_win_get_width(M.win) ~= width then
    pcall(vim.api.nvim_win_set_width, M.win, width)
  end
end

-- yazi.nvim (and similar pickers) restore focus to the window that was active
-- when they launched and :edit the chosen file there. When that window is the
-- sidebar, move the file out to a normal window and take the sidebar back.
local function reclaim_sidebar()
  if not M.is_open() then
    return
  end
  local foreign = vim.api.nvim_win_get_buf(M.win)
  if M.buf and vim.api.nvim_buf_is_valid(M.buf) and foreign == M.buf then
    return
  end
  local target
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if is_normal_window(win) then
      target = win
      break
    end
  end
  if not target then
    -- Sidebar was the only window; let the file keep it.
    M.win = nil
    return
  end
  vim.api.nvim_win_set_buf(target, foreign)
  vim.api.nvim_set_current_win(target)
  M.render()
  vim.api.nvim_win_set_buf(M.win, M.buf)
  M.apply_width()
  M.update_selection()
end

local function ensure_resize_autocmd()
  if M.augroup then
    return
  end
  M.augroup = vim.api.nvim_create_augroup("MasterHandSidebar", { clear = true })
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = M.augroup,
    callback = function()
      -- Cheap cached-state check only; the reroute runs outside the event.
      if M.is_open() and vim.api.nvim_win_get_buf(M.win) ~= M.buf then
        vim.schedule(reclaim_sidebar)
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = M.augroup,
    callback = function()
      if M.is_open() then
        vim.schedule(M.apply_width)
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinResized", {
    group = M.augroup,
    callback = function()
      M.note_resized(vim.v.event.windows or {})
    end,
  })
end

-- Remember manual resizes so refreshes/reopens keep the user's width.
-- WinResized events are batched, so compare against the width we last set
-- instead of using a flag around nvim_win_set_width.
function M.note_resized(windows)
  if not M.is_open() then
    return
  end
  for _, id in ipairs(windows) do
    if id == M.win then
      local width = vim.api.nvim_win_get_width(M.win)
      if width ~= M.applied_width then
        M.user_width = width
      end
      return
    end
  end
end

local function jump_to_suggestion(index)
  local r = (M.suggestion_ranges or {})[index]
  if not r or not M.is_open() or not M.buf or not vim.api.nvim_buf_is_valid(M.buf) then
    return
  end
  pcall(vim.api.nvim_win_set_cursor, M.win, { r.first, 0 })
  M.update_selection()
end

-- Tab/S-Tab move between suggestion blocks instead of line-by-line, wrapping
-- at the ends so repeated presses cycle the whole list.
function M.select_next()
  local ranges = M.suggestion_ranges or {}
  if #ranges == 0 or not M.is_open() then
    return
  end
  local line = vim.api.nvim_win_get_cursor(M.win)[1]
  for i, r in ipairs(ranges) do
    if r.first > line then
      jump_to_suggestion(i)
      return
    end
  end
  jump_to_suggestion(1)
end

function M.select_prev()
  local ranges = M.suggestion_ranges or {}
  if #ranges == 0 or not M.is_open() then
    return
  end
  local line = vim.api.nvim_win_get_cursor(M.win)[1]
  for i = #ranges, 1, -1 do
    if ranges[i].first < line then
      jump_to_suggestion(i)
      return
    end
  end
  jump_to_suggestion(#ranges)
end

-- Buffer-local keys attach at buffer creation so a sidebar buffer recreated
-- after being wiped (e.g. reclaimed from a picker's :edit) keeps its keymap.
attach_keymaps = function(buf)
  local map = function(lhs, rhs)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, silent = true })
  end
  map("q", M.close)
  map("r", function()
    require("master-hand").suggest()
  end)
  map("c", function()
    require("master-hand").cancel()
  end)
  map("<CR>", function()
    require("master-hand").suggestion_menu()
  end)
  map("<Tab>", M.select_next)
  map("<S-Tab>", M.select_prev)
  map("a", function()
    require("master-hand").accept_suggestion()
  end)
  map("d", function()
    require("master-hand").feedback("dismissed")
  end)
  map("p", function()
    require("master-hand").feedback("postponed")
  end)
  map("K", M.preview_selected)
  map("v", M.view_selected)
  map("y", function()
    require("master-hand").yank_suggestion_prompt()
  end)
  map("o", M.open_selected_file)
  map("u", function()
    require("master-hand").undo_dismiss()
  end)
  map("?", function()
    M.show_help = not M.show_help
    M.render()
  end)
  for i = 1, 9 do
    local idx = i
    map(tostring(i), function()
      jump_to_suggestion(idx)
    end)
  end
  -- Buffer-local, dies with the wiped buffer on close; only reads cursor state.
  vim.api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = M.update_selection })
end

-- opts.focus overrides ui.focus config; default keeps the cursor in the
-- user's window so opens/refreshes never hijack typing.
function M.open(open_opts)
  open_opts = open_opts or {}
  local focus = open_opts.focus
  if focus == nil then
    focus = (config.get().ui or {}).focus == true
  end
  M.render()
  if M.is_open() then
    M.apply_width()
    if focus then
      vim.api.nvim_set_current_win(M.win)
    end
    return
  end
  local prev_win = vim.api.nvim_get_current_win()
  local opts = config.get().ui
  vim.cmd(opts.side == "left" and "topleft vertical new" or "botright vertical new")
  M.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(M.win, M.buf)
  vim.wo[M.win].wrap = true
  M.apply_width()
  ensure_resize_autocmd()
  if not focus and vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end
  M.update_selection()
end

function M.close()
  close_preview()
  if M.is_open() then
    vim.api.nvim_win_close(M.win, true)
  end
  M.win = nil
end

function M.suggestion_under_cursor()
  if not M.buf or not vim.api.nvim_buf_is_valid(M.buf) then
    return nil
  end
  local win = M.is_open() and M.win or vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= M.buf then
    return nil
  end
  local r = range_at(vim.api.nvim_win_get_cursor(win)[1])
  if r then
    return state.suggestion(r.index)
  end
end

local function wrapped(prefix, text, width)
  local out = {}
  local max_width = math.max(20, width - #prefix)
  for _, raw in ipairs(vim.split(one_line(text), "%s+", { trimempty = true })) do
    local last = out[#out]
    if not last then
      table.insert(out, prefix .. raw)
    elseif #last + #raw + 1 <= max_width + #prefix then
      out[#out] = last .. " " .. raw
    else
      table.insert(out, string.rep(" ", #prefix) .. raw)
    end
  end
  if #out == 0 then
    table.insert(out, prefix)
  end
  return out
end

function M.preview_selected()
  if M.preview_win and pcall(vim.api.nvim_win_is_valid, M.preview_win) and vim.api.nvim_win_is_valid(M.preview_win) then
    close_preview()
    return
  end
  local s = M.suggestion_under_cursor()
  if not s then
    vim.notify("no suggestion under cursor", vim.log.levels.WARN)
    return
  end
  local width = math.max(1, math.min(60, (vim.o.columns or 80) - 4))
  local preview_lines = { one_line(s.title) }
  vim.list_extend(preview_lines, wrapped("reason: ", s.reason, width))
  table.insert(preview_lines, string.format("confidence: %.2f | action: %s", s.confidence or 0, one_line(s.action_type)))
  if s.files and #s.files > 0 then
    table.insert(preview_lines, "files: " .. one_line(table.concat(s.files, ", ")))
  end
  table.insert(preview_lines, "next: " .. one_line(s.next_action))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, preview_lines)
  local height = math.min(#preview_lines, 15)
  local ok, win = pcall(vim.api.nvim_open_win, buf, false, {
    relative = "cursor",
    width = width,
    height = height,
    row = 1,
    col = 1,
    style = "minimal",
    border = "rounded",
    -- Informational only; keep it out of wincmd-based window navigation
    -- (zellij-nav.nvim and friends) so it never traps focus.
    focusable = false,
  })
  if not ok then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    vim.notify("preview failed: " .. tostring(win), vim.log.levels.ERROR)
    return
  end
  M.preview_buf = buf
  M.preview_win = win
  M.preview_id = s.id
  M.preview_group = vim.api.nvim_create_augroup("MasterHandPreview", { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "BufLeave" }, {
    group = M.preview_group,
    buffer = M.buf,
    once = true,
    callback = close_preview,
  })
end

M.text_bufs = {}

function M.show_text(title, text)
  -- Reuse the buffer for a given title; naming a second buffer the same title raises E95.
  local buf = M.text_bufs[title]
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    pcall(vim.api.nvim_buf_set_name, buf, title)
    M.text_bufs[title] = buf
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text or "", "\n", { plain = true }))
  vim.bo[buf].modifiable = false
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 then
    vim.api.nvim_set_current_win(win)
  else
    -- Never split the sidebar or a floating window (e.g. yazi.nvim's picker).
    if not is_normal_window(vim.api.nvim_get_current_win()) then
      goto_previous_normal_window()
    end
    vim.cmd("vnew")
    vim.api.nvim_win_set_buf(0, buf)
  end
end

function M.view_selected()
  local s = M.suggestion_under_cursor()
  if s then
    M.show_text(s.title, vim.inspect(s))
    return
  end
  if state.data.last_command then
    M.show_text("Master Hand Command Output", vim.inspect(state.data.last_command))
  end
end

local function absolute_file(file)
  if not file or file == "" then
    return nil
  end
  if file:match("^/") then
    return file
  end
  return (state.data.root or vim.uv.cwd()) .. "/" .. file
end

function M.open_selected_file(s)
  s = s or M.suggestion_under_cursor()
  if not s then
    vim.notify("No suggestion under cursor", vim.log.levels.WARN)
    return
  end
  local file = s.files and s.files[1]
  if not file or file == "" then
    vim.notify("suggestion has no files", vim.log.levels.WARN)
    return
  end
  if not goto_previous_normal_window() then
    vim.cmd("vsplit")
  end
  local ok, err = pcall(vim.cmd, "edit " .. vim.fn.fnameescape(absolute_file(file)))
  if not ok then
    vim.notify("open file failed: " .. tostring(err), vim.log.levels.ERROR)
  end
end

return M
