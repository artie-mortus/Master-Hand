-- Ripgrep and tree-sitter helpers for related files and current-buffer symbols.
local config = require("master-hand.config")
local path = require("master-hand.path")
local M = {}

-- Search runs from context building; keep it short-bounded like git, never model-length.
local function timeout_ms()
  return math.min(config.get().commands.timeout_ms or 10000, 3000)
end

local function ignored_args()
  local args = {}
  for _, pat in ipairs(config.get().ignore or {}) do
    table.insert(args, "--glob")
    table.insert(args, "!" .. pat)
  end
  return args
end

local function rg_args(query)
  -- --sort=path keeps hit order (and thus the truncated hit set) identical
  -- across runs; unsorted rg walks files in parallel, nondeterministically.
  local args = { "rg", "--line-number", "--column", "--no-heading", "--smart-case", "--sort", "path", "--max-count", "5" }
  vim.list_extend(args, ignored_args())
  -- -e keeps a query starting with "-" from being parsed as an rg flag.
  table.insert(args, "-e")
  table.insert(args, query)
  return args
end

local function rg_match_args(pattern)
  local args = { "rg", "--vimgrep", "--no-heading", "--smart-case" }
  vim.list_extend(args, ignored_args())
  table.insert(args, "-e")
  table.insert(args, pattern)
  return args
end

local function parse_rg(res, limit)
  local out = {}
  if res.code ~= 0 and (res.stdout or "") == "" then
    return out
  end
  for line in (res.stdout or ""):gmatch("[^\n]+") do
    local file, lnum, col, text = line:match("^([^:]+):(%d+):(%d+):(.*)$")
    if file and not path.is_ignored(file, config.get().ignore) then
      table.insert(out, { file = file, lnum = tonumber(lnum), col = tonumber(col), text = vim.trim(text) })
      if #out >= limit then
        break
      end
    end
  end
  return out
end

-- rg is optional; every search degrades to {} when it is missing or fails.
local function rg_available()
  return vim.fn.executable("rg") == 1
end

function M.rg(root, query, limit)
  if not query or query == "" or not rg_available() then
    return {}
  end
  limit = limit or 40
  local ok, res = pcall(function()
    return vim.system(rg_args(query), { cwd = root, text = true, timeout = timeout_ms() }):wait()
  end)
  if not ok then
    return {}
  end
  return parse_rg(res, limit)
end

-- Async twin of M.rg. Same argv/timeout; parse + cb run on the main loop
-- (parse_rg uses path.is_ignored -> vim.fn, banned in on_exit's fast-event
-- context). Failures degrade to {} and cb always runs.
function M.rg_async(root, query, limit, cb)
  if not query or query == "" or not rg_available() then
    cb({})
    return
  end
  limit = limit or 40
  local ok = pcall(vim.system, rg_args(query), { cwd = root, text = true, timeout = timeout_ms() }, function(res)
    vim.schedule(function()
      cb(parse_rg(res, limit))
    end)
  end)
  if not ok then
    cb({})
  end
end

function M.rg_matches_async(root, pattern, limit, cb)
  if not pattern or pattern == "" or not rg_available() then
    cb({})
    return
  end
  limit = limit or 100
  local ok = pcall(vim.system, rg_match_args(pattern), { cwd = root, text = true, timeout = timeout_ms() }, function(res)
    vim.schedule(function()
      cb(parse_rg(res, limit))
    end)
  end)
  if not ok then
    cb({})
  end
end

function M.goal_terms(goal)
  local terms, seen = {}, {}
  for word in tostring(goal or ""):gmatch("[%w_%-]+") do
    if #word >= 4 and not seen[word:lower()] then
      seen[word:lower()] = true
      table.insert(terms, word)
    end
  end
  return terms
end

local MAX_GOAL_TERMS = 8

local function add_goal_hits(out, seen, hits, term)
  for _, hit in ipairs(hits) do
    local key = hit.file .. ":" .. hit.lnum
    if not seen[key] then
      seen[key] = true
      hit.term = term
      table.insert(out, hit)
    end
  end
end

function M.related_to_goal(root, goal, limit)
  local out, seen = {}, {}
  local terms = M.goal_terms(goal)
  for i, term in ipairs(terms) do
    if i > MAX_GOAL_TERMS then
      break
    end
    add_goal_hits(out, seen, M.rg(root, term, limit or 20), term)
  end
  return out
end

-- Async twin of related_to_goal. Terms run one rg at a time (bounded to
-- MAX_GOAL_TERMS) so a snapshot never fans out into parallel rg processes.
function M.related_to_goal_async(root, goal, limit, cb)
  local out, seen = {}, {}
  local terms = M.goal_terms(goal)
  local max_terms = math.min(#terms, MAX_GOAL_TERMS)
  local i = 0
  local function next_term()
    i = i + 1
    if i > max_terms then
      cb(out)
      return
    end
    local term = terms[i]
    M.rg_async(root, term, limit or 20, function(hits)
      add_goal_hits(out, seen, hits, term)
      next_term()
    end)
  end
  next_term()
end

function M.symbols(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr)
  if not ok or not parser then
    return {}
  end
  local lang = parser:lang()
  local okq, query = pcall(vim.treesitter.query.get, lang, "locals")
  if not okq or not query then
    return {}
  end
  local tree = parser:parse()[1]
  if not tree then
    return {}
  end
  local out = {}
  for id, node in query:iter_captures(tree:root(), bufnr, 0, -1) do
    local name = query.captures[id]
    if name and name:match("definition") then
      local text = vim.treesitter.get_node_text(node, bufnr)
      local row = node:range()
      table.insert(out, { name = text, lnum = row + 1, kind = name })
    end
  end
  return out
end

return M
