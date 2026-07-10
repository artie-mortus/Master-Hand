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

local commands = {
  MasterHand = {
    fn = function()
      mh.open()
    end,
    opts = {},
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
