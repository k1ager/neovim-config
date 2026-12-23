-- Tells basedpyright and ruff the names LeetCode's Python 3 predefines (List, ListNode, heapq, ...) by writing
-- three files into the solutions directory at each :Leet: leetcode_prelude.py (prelude.py as a module),
-- __builtins__.pyi (basedpyright reads it as part of the builtins there) and .ruff.toml (F821 off: ruff cannot
-- know the names).
local buffers = require "user.leetcode.buffers"

local M = {}

-- The start of HEADER by which a file is known as this config's. It stays as HEADER's words change: otherwise every
-- file written before would look foreign for ever.
local OURS = "# Written by the Neovim config"
local HEADER = OURS .. " (lua/user/leetcode/python.lua); changes here are overwritten at :Leet."

-- prelude.py is found on 'runtimepath', where this config's directory is: the one beside this module.
local PRELUDE = "lua/user/leetcode/prelude.py"
local MODULE = "leetcode_prelude" -- the name of prelude.py beside the solutions

local function read(path)
  local file = io.open(path, "r")
  if not file then return nil end
  local text = file:read "a"
  file:close()
  return text
end

--- The path of prelude.py.
---@return string
function M.prelude_path()
  local path = vim.api.nvim_get_runtime_file(PRELUDE, false)[1]
  if not path then error(("%s is not on 'runtimepath'"):format(PRELUDE), 0) end
  return path
end

local function prelude() return assert(read(M.prelude_path())) end

-- The stub imports the module and is not prelude.py itself: basedpyright gives a name bound more than once in a stub
-- all its bindings at once, but from a module the one bound last, as at LeetCode.
local function contents()
  return {
    [MODULE .. ".py"] = HEADER .. "\n" .. prelude(),
    ["__builtins__.pyi"] = ("%s\nfrom %s import *\n"):format(HEADER, MODULE),
    [".ruff.toml"] = HEADER .. '\n[lint]\nignore = ["F821"]\n',
  }
end

local function leave_alone(path, why)
  vim.notify(
    ("LeetCode: %s %s, so it is left as it is; basedpyright and ruff may flag names LeetCode predefines (List, ListNode, ...)."):format(
      path,
      why
    ),
    vim.log.levels.WARN
  )
end

-- Puts `text` at `path` through a new file beside it, renamed over it: a failed write leaves the old file whole
-- and no new one behind, and the rename replaces whatever is at `path` without writing through it.
local function replace(path, text)
  local fd, tmp = vim.uv.fs_mkstemp(path .. ".XXXXXX")
  if not fd then error(("could not write %s: %s"):format(path, tmp), 0) end
  local done, err = vim.uv.fs_write(fd, text)
  if done and done ~= #text then
    done, err = nil, "only part of it was written"
  end
  local closed, close_err = vim.uv.fs_close(fd)
  if done and not closed then
    done, err = nil, close_err
  end
  if done then
    done, err = vim.uv.fs_rename(tmp, path)
  end
  if done then return end
  local removed, remove_err = vim.uv.fs_unlink(tmp)
  error(
    ("could not write %s: %s%s"):format(path, err, removed and "" or ("; %s is left: %s"):format(tmp, remove_err)),
    0
  )
end

-- Writes `text` to `path`, unless it is there already or the file there is not this config's: one that does not
-- start with OURS, cannot be read or is no regular file (a symbolic link, say) is left alone.
local function put(path, text)
  local stat, stat_err, stat_code = vim.uv.fs_lstat(path)
  if not stat and stat_code ~= "ENOENT" then error(stat_err, 0) end
  if stat and stat.type ~= "file" then
    return leave_alone(path, stat.type == "link" and "is a symbolic link" or "is not a regular file")
  end
  if stat then
    local now = read(path)
    if now == text then return end
    if not now then return leave_alone(path, "cannot be read") end
    if not vim.startswith(now, OURS) then return leave_alone(path, "was not written by this config") end
  end
  replace(path, text)
end

--- leetcode.nvim's `enter` hook: writes the files into the solutions directory. Raises when it cannot (the plugin
--- reports it as a bad hook).
function M.on_enter()
  for name, text in pairs(contents()) do
    put(buffers.home() .. "/" .. name, text)
  end
end

--- leetcode.nvim's `leave` hook: the files stay, for solutions edited without LeetCode.
function M.on_leave() end

return M
