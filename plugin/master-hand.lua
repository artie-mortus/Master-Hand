-- Neovim entrypoint: registers :MasterHand commands and short :MH aliases.
if vim.g.loaded_master_hand == 1 then
  return
end
vim.g.loaded_master_hand = 1

local mh = require("master-hand")
local completion = require("master-hand.complete")

local function model_complete(arglead, cmdline, cursorpos)
  return completion.model_complete(arglead, cmdline, cursorpos)
end

local function auth_complete(arglead)
  return completion.auth_complete(arglead)
end

local function reset_complete()
  return { "goals", "suggestions", "all" }
end

-- :MH <subcommand> consolidates the command surface. Every subcommand routes
-- to the same function as its dedicated :MH*/:MasterHand* command; the long
-- forms stay for muscle memory and scripts.
local mh_subcommands = {
  open = function()
    mh.open()
  end,
  close = function()
    mh.close()
  end,
  toggle = function()
    mh.toggle()
  end,
  ask = function(rest, opts)
    mh.ask(table.concat(rest, " "), opts.range > 0 and { opts.line1, opts.line2 } or nil)
  end,
  explain = function(_, opts)
    mh.explain(opts.range > 0 and { opts.line1, opts.line2 } or nil)
  end,
  review = function()
    mh.review()
  end,
  commit = function()
    mh.commit_msg()
  end,
  plan = function()
    mh.plan()
  end,
  suggest = function()
    mh.suggest()
  end,
  cancel = function()
    mh.cancel()
  end,
  pick = function()
    mh.pick()
  end,
  status = function()
    mh.status()
  end,
  goal = function(rest)
    mh.set_goal(table.concat(rest, " "))
  end,
  next = function(rest)
    mh.set_next(table.concat(rest, " "))
  end,
  model = function(rest)
    mh.model(rest)
  end,
  auth = function(rest)
    mh.auth(rest)
  end,
  modelstatus = function()
    mh.model_status()
  end,
  context = function()
    mh.context()
  end,
  index = function()
    mh.index()
  end,
  diff = function(rest)
    mh.prepare_diff(table.concat(rest, " "))
  end,
  approve = function(rest)
    mh.approve(rest[1])
  end,
  reject = function(rest)
    mh.reject(rest[1])
  end,
  run = function(rest)
    mh.run_command(rest)
  end,
  pending = function()
    mh.pending()
  end,
  send = function(rest)
    mh.approve_suggestion(rest[1])
  end,
  sync = function()
    mh.sync()
  end,
  search = function(rest)
    mh.search(table.concat(rest, " "))
  end,
  todo = function()
    mh.todo()
  end,
  changed = function()
    mh.changed()
  end,
  test = function()
    mh.test()
  end,
  history = function()
    mh.history()
  end,
  reset = function(rest)
    mh.reset(rest[1])
  end,
}

local mh_subcommand_names = vim.tbl_keys(mh_subcommands)
table.sort(mh_subcommand_names)

local function mh_dispatch(opts)
  local sub = opts.fargs[1]
  if not sub then
    mh.open()
    return
  end
  local handler = mh_subcommands[sub]
  if not handler then
    vim.notify("Master Hand: unknown subcommand '" .. sub .. "'; :MH <Tab> lists them", vim.log.levels.WARN)
    return
  end
  local rest = {}
  for i = 2, #opts.fargs do
    table.insert(rest, opts.fargs[i])
  end
  handler(rest, opts)
end

local function mh_dispatch_complete(arglead, cmdline, _)
  local parts = vim.split(cmdline or "", "%s+", { trimempty = true })
  -- parts[1] is the command word (possibly with a range prefix attached).
  local completing_sub = #parts <= 1 or (#parts == 2 and arglead ~= "")
  if completing_sub then
    local out = {}
    for _, name in ipairs(mh_subcommand_names) do
      if name:find(arglead, 1, true) == 1 then
        table.insert(out, name)
      end
    end
    return out
  end
  local sub = parts[2]
  local tail = (cmdline or ""):gsub("^%s*%S+%s+%S+%s*", "")
  if sub == "model" then
    return model_complete(arglead, "MHModel " .. tail, 0)
  end
  if sub == "auth" then
    return auth_complete(arglead)
  end
  if sub == "reset" then
    return vim.tbl_filter(function(name)
      return name:find(arglead, 1, true) == 1
    end, reset_complete())
  end
  return {}
end

local commands = {
  MasterHand = {
    fn = mh_dispatch,
    opts = { nargs = "*", range = true, complete = mh_dispatch_complete },
    aliases = { "MH" },
  },
  MasterHandClose = {
    fn = function()
      mh.close()
    end,
    opts = {},
    aliases = { "MHClose" },
  },
  MasterHandToggle = {
    fn = function()
      mh.toggle()
    end,
    opts = {},
    aliases = { "MHToggle" },
  },
  MasterHandAsk = {
    fn = function(opts)
      mh.ask(opts.args, opts.range > 0 and { opts.line1, opts.line2 } or nil)
    end,
    opts = { nargs = "*", range = true },
    aliases = { "MHAsk" },
  },
  MasterHandReview = {
    fn = function()
      mh.review()
    end,
    opts = {},
    aliases = { "MHReview" },
  },
  MasterHandCommitMsg = {
    fn = function()
      mh.commit_msg()
    end,
    opts = {},
    aliases = { "MHCommitMsg" },
  },
  MasterHandExplain = {
    fn = function(opts)
      mh.explain(opts.range > 0 and { opts.line1, opts.line2 } or nil)
    end,
    opts = { range = true },
    aliases = { "MHExplain" },
  },
  MasterHandPick = {
    fn = function()
      mh.pick()
    end,
    opts = {},
    aliases = { "MHPick" },
  },
  MasterHandGoal = {
    fn = function(opts)
      mh.set_goal(opts.args)
    end,
    opts = { nargs = "+" },
    aliases = { "MHGoal" },
  },
  MasterHandNext = {
    fn = function(opts)
      mh.set_next(opts.args)
    end,
    opts = { nargs = "*" },
    aliases = { "MHNext", "MHShort" },
  },
  MasterHandPlan = {
    fn = function()
      mh.plan()
    end,
    opts = {},
    aliases = { "MHPlan" },
  },
  MasterHandSuggest = {
    fn = function()
      mh.suggest()
    end,
    opts = {},
    aliases = { "MHSuggest" },
  },
  MasterHandCancel = {
    fn = function()
      mh.cancel()
    end,
    opts = {},
    aliases = { "MHCancel" },
  },
  MasterHandModelSuggest = {
    fn = function()
      mh.model_suggest()
    end,
    opts = {},
    aliases = { "MHModelSuggest" },
  },
  MasterHandStatus = {
    fn = function()
      mh.status()
    end,
    opts = {},
    aliases = { "MHStatus" },
  },
  MasterHandModel = {
    fn = function(opts)
      mh.model(opts.fargs)
    end,
    opts = { nargs = "*", complete = model_complete },
    aliases = { "MHModel" },
  },
  MasterHandAuth = {
    fn = function(opts)
      mh.auth(opts.fargs)
    end,
    opts = { nargs = "*", complete = auth_complete },
    aliases = { "MHAuth" },
  },
  MasterHandModelStatus = {
    fn = function()
      mh.model_status()
    end,
    opts = {},
    aliases = { "MHModelStatus" },
  },
  MasterHandContext = {
    fn = function()
      mh.context()
    end,
    opts = {},
    aliases = { "MHContext" },
  },
  MasterHandIndex = {
    fn = function()
      mh.index()
    end,
    opts = {},
    aliases = { "MHIndex" },
  },
  MasterHandDiff = {
    fn = function(opts)
      mh.prepare_diff(opts.args)
    end,
    opts = { nargs = "*" },
    aliases = { "MHDiff" },
  },
  MasterHandApprove = {
    fn = function(opts)
      mh.approve(opts.args)
    end,
    opts = { nargs = "?" },
    aliases = { "MHApprove" },
  },
  MasterHandReject = {
    fn = function(opts)
      mh.reject(opts.args)
    end,
    opts = { nargs = "?" },
    aliases = { "MHReject" },
  },
  MasterHandRun = {
    fn = function(opts)
      mh.run_command(opts.fargs)
    end,
    opts = { nargs = "+" },
    aliases = { "MHRun" },
  },
  MasterHandPending = {
    fn = function()
      mh.pending()
    end,
    opts = {},
    aliases = { "MHPending" },
  },
  MasterHandApproveSuggestion = {
    fn = function(opts)
      mh.approve_suggestion(opts.args)
    end,
    opts = { nargs = "?" },
    aliases = { "MHApproveSuggestion", "MHSend" },
  },
  MasterHandSync = {
    fn = function()
      mh.sync()
    end,
    opts = {},
    aliases = { "MHSync" },
  },
  MasterHandSearch = {
    fn = function(opts)
      mh.search(opts.args)
    end,
    opts = { nargs = "+" },
    aliases = { "MHSearch" },
  },
  MasterHandTodo = {
    fn = function()
      mh.todo()
    end,
    opts = {},
    aliases = { "MHTodo" },
  },
  MasterHandChanged = {
    fn = function()
      mh.changed()
    end,
    opts = {},
    aliases = { "MHChanged" },
  },
  MasterHandTest = {
    fn = function()
      mh.test()
    end,
    opts = {},
    aliases = { "MHTest" },
  },
  MasterHandHistory = {
    fn = function()
      mh.history()
    end,
    opts = {},
    aliases = { "MHHistory" },
  },
  MasterHandReset = {
    fn = function(opts)
      mh.reset(opts.args)
    end,
    opts = { nargs = "?", complete = reset_complete },
    aliases = { "MHReset" },
  },
}

for name, command in pairs(commands) do
  vim.api.nvim_create_user_command(name, command.fn, command.opts)
  for _, alias in ipairs(command.aliases) do
    vim.api.nvim_create_user_command(alias, command.fn, command.opts)
  end
end

local plug_maps = {
  { "<Plug>(MasterHandToggle)", "toggle" },
  { "<Plug>(MasterHandSuggest)", "suggest" },
  { "<Plug>(MasterHandCancel)", "cancel" },
  { "<Plug>(MasterHandPlan)", "plan" },
  { "<Plug>(MasterHandAsk)", "ask" },
  { "<Plug>(MasterHandPick)", "pick" },
  { "<Plug>(MasterHandReview)", "review" },
  { "<Plug>(MasterHandTodo)", "todo" },
  { "<Plug>(MasterHandExplain)", "explain" },
}

for _, map in ipairs(plug_maps) do
  local lhs, method = map[1], map[2]
  vim.keymap.set("n", lhs, function()
    require("master-hand")[method]()
  end, { silent = true })
end

-- Visual-mode maps carry the selection range into the command.
vim.keymap.set("x", "<Plug>(MasterHandAsk)", ":MasterHandAsk<CR>", { silent = true })
vim.keymap.set("x", "<Plug>(MasterHandExplain)", ":MasterHandExplain<CR>", { silent = true })
