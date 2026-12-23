-- A JSON object kept in a file, written whole or not at all.
local bit = require "bit"

local M = {}

local PRIVATE_FILE, PRIVATE_DIR = 384, 448 -- 0600, 0700
-- 0666 and 0755, less the umask: the modes Neovim gives any file and directory it makes
local SHARED_FILE, SHARED_DIR = 438, 493

--- The JSON object in the file `path`: an empty table when there is no file or it holds anything else. It cannot
--- tell a missing file from a damaged one: `read_text` is for the caller that must.
function M.read(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  local decoded, data = pcall(vim.json.decode, ok and table.concat(lines, "\n") or "")
  -- (`[]` is an empty table too: as good as no file)
  if decoded and type(data) == "table" and (next(data) == nil or not vim.islist(data)) then return data end
  return {}
end

--- The text of the regular file `path`, of at most `max_bytes`. Never blocks: a FIFO there (or a symlink to
--- one) would hang Neovim on a plain open, so the file is opened without waiting for a writer and refused
--- unless what was opened is a regular file. Returns nil without a reason when there is no file; nil and why,
--- naming the file, when it cannot be read, is no regular file or is larger.
---@param path string
---@param max_bytes integer
---@return string? text
---@return string? reason
function M.read_text(path, max_bytes)
  local flags = bit.bor(vim.uv.constants.O_RDONLY, vim.uv.constants.O_NONBLOCK)
  local fd, open_err, open_code = vim.uv.fs_open(path, flags, 0)
  if not fd then
    if open_code == "ENOENT" then return nil end
    return nil, open_err
  end
  local stat, err = vim.uv.fs_fstat(fd)
  local text, reason
  if not stat then
    reason = ("%s: %s"):format(path, err)
  elseif stat.type ~= "file" then
    reason = ("%s: not a regular file"):format(path)
  elseif stat.size > max_bytes then
    reason = ("%s: larger than %d bytes"):format(path, max_bytes)
  else
    text, err = vim.uv.fs_read(fd, stat.size, 0)
    if not text then reason = ("%s: %s"):format(path, err) end
  end
  vim.uv.fs_close(fd)
  return text, reason
end

-- Makes `dir` and any missing parent, the new ones with `mode`. A directory that cannot be made is left for the
-- write into it to meet.
local function make_dir(dir, mode)
  local made, err = pcall(vim.fn.mkdir, dir, "p", mode)
  if not made and not tostring(err):find("E739:", 1, true) then error(err, 0) end
end

-- Whether `dir`, made when missing, may hold a file only the user can read: a directory (no symlink) of the
-- user's own, which is then narrowed to the user (its group and others lose every right; the user's own rights
-- stay as they are, so a directory the user made read-only stays so).
local function private_dir(dir)
  make_dir(dir, PRIVATE_DIR)
  local stat = vim.uv.fs_lstat(dir)
  if not stat or stat.type ~= "directory" or stat.uid ~= vim.uv.getuid() then return false end
  return vim.uv.fs_chmod(dir, bit.band(stat.mode, PRIVATE_DIR)) ~= nil
end

-- A new file `path` opened for writing with `mode` (less the umask). Never opens what is at that name already:
-- a symlink planted there would point the write at another file. Whatever is there is removed, once.
local function create(path, mode)
  local fd, _, code = vim.uv.fs_open(path, "wx", mode)
  if code == "EEXIST" and vim.uv.fs_unlink(path) then fd = vim.uv.fs_open(path, "wx", mode) end
  return fd
end

-- Writes `text` to `fd` and onto the disk, and says whether that worked: without the sync, a power loss after the
-- rename can leave the file empty.
local function write_synced(fd, text) return vim.uv.fs_write(fd, text) == #text and vim.uv.fs_fsync(fd) ~= nil end

--- Write `data` to the file `path` as a JSON object, and say whether that worked. It is written beside the
--- file and moved over it: another Neovim never reads half of it, and a write that stops halfway leaves the old
--- file. With `opts.private`, the file is one only the user can read (0600), in a directory of the user's own,
--- made 0700 or narrowed to the user; anything else there (a symlink, another user's directory) is refused.
---@param path string
---@param data table
---@param opts? { private: boolean? }
---@return boolean
function M.write(path, data, opts)
  local private = opts ~= nil and opts.private == true
  local text = vim.json.encode(next(data) and data or vim.empty_dict()) .. "\n"
  local dir = vim.fs.dirname(path)
  if private then
    if not private_dir(dir) then return false end
  else
    make_dir(dir, SHARED_DIR)
  end
  local beside = ("%s.%d.tmp"):format(path, vim.uv.os_getpid())
  local fd = create(beside, private and PRIVATE_FILE or SHARED_FILE)
  if not fd then return false end
  local written = write_synced(fd, text)
  local closed = vim.uv.fs_close(fd)
  if written and closed and vim.uv.fs_rename(beside, path) then return true end
  vim.uv.fs_unlink(beside)
  return false
end

return M
