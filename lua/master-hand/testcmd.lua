-- Deterministic test-command inference. No process spawning.
local M = {}

local MAX_READ = 65536

local function join(root, name)
  return (root or vim.uv.cwd()) .. "/" .. name
end

local function exists(root, name)
  return vim.uv.fs_stat(join(root, name)) ~= nil
end

local function read_small(root, name)
  local file = join(root, name)
  local stat = vim.uv.fs_stat(file)
  if not stat or stat.type ~= "file" or stat.size > MAX_READ then
    return nil
  end
  local fd = vim.uv.fs_open(file, "r", 438)
  if not fd then
    return nil
  end
  local data = vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  return data
end

local function package_manager(root)
  if exists(root, "pnpm-lock.yaml") then
    return "pnpm"
  end
  if exists(root, "yarn.lock") then
    return "yarn"
  end
  return "npm"
end

local function has_package_test(root)
  local raw = read_small(root, "package.json")
  if not raw then
    return false
  end
  local ok, decoded = pcall(vim.json.decode, raw)
  return ok
    and type(decoded) == "table"
    and type(decoded.scripts) == "table"
    and type(decoded.scripts.test) == "string"
    and decoded.scripts.test ~= ""
end

local function has_make_test(root)
  local raw = read_small(root, "Makefile")
  -- Anchor to line start so targets like "pretest:" or "unittest:" do not match.
  return raw and (raw:match("^test%s*:") or raw:match("\ntest%s*:")) ~= nil
end

function M.infer(root)
  root = root or vim.uv.cwd()
  if has_package_test(root) then
    return { package_manager(root), "test" }
  end
  if exists(root, "Cargo.toml") then
    return { "cargo", "test" }
  end
  if exists(root, "go.mod") then
    return { "go", "test", "./..." }
  end
  if exists(root, "pyproject.toml") or exists(root, "pytest.ini") or exists(root, "setup.py") then
    return { "pytest" }
  end
  if has_make_test(root) then
    return { "make", "test" }
  end
  if exists(root, "tests/run.lua") then
    return { "nvim", "--headless", "-u", "NONE", "+set rtp+=.", "-l", "tests/run.lua" }
  end
  return nil, "no test setup detected"
end

return M
