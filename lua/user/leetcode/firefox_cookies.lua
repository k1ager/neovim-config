-- The cookies of LibreWolf and Firefox, read from a private copy of a profile's cookie database: the live file is
-- never opened by SQLite (the browser locks it and keeps recent rows only in its write-ahead log). The copy holds
-- every site's cookies: it lives in a 0700 directory and is deleted on every path. Knows nothing of LeetCode.
local M = {}

-- The schema version this reader knows (`PRAGMA user_version`, Firefox 153). Before adding one, check that
-- moz_cookies still has the columns SELECTed below and that `expiry` is still in milliseconds (since schema 15).
M.SCHEMA = 17

-- How long one run of sqlite3 may take.
M._timeout_ms = 5000 -- for tests

-- Profile roots, relative to $HOME: the XDG and legacy places of each browser.
local ROOTS = {
  { browser = "LibreWolf", path = ".config/librewolf/librewolf" },
  { browser = "LibreWolf", path = ".librewolf" },
  { browser = "Firefox", path = ".config/mozilla/firefox" },
  { browser = "Firefox", path = ".mozilla/firefox" },
}
local DATABASE = "cookies.sqlite"
-- What SQLite may have beside the database: a copy without its write-ahead log misses the newest rows.
local FILES = { DATABASE, DATABASE .. "-wal", DATABASE .. "-journal" }
local COPY_TRIES = 3
local PRIVATE_DIR = 448 -- 0700
-- What a name or host may be made of before it is quoted into SQL.
local SAFE_WORD = "^[%w%._-]+$"
-- The columns read, in order, with the type each has in sqlite3's JSON.
local COLUMNS = {
  { name = "name", type = "string" },
  { name = "value", type = "string" },
  { name = "host", type = "string" },
  { name = "expiry", type = "number" },
  { name = "creationTime", type = "number" },
  { name = "originAttributes", type = "string" },
}

---@class user.leetcode.Profile
---@field browser "LibreWolf"|"Firefox"
---@field name string the directory's name inside its root
---@field dir string absolute

---@class user.leetcode.CookieRow
---@field name string
---@field value string
---@field host string
---@field expiry number milliseconds since the epoch
---@field creationTime number microseconds since the epoch
---@field originAttributes string empty outside a container tab and partitioning

--- Whether the sqlite3 program, which reads the copies, is installed.
---@return boolean
function M.can_read() return vim.fn.executable "sqlite3" == 1 end

local function home() return assert(vim.env.HOME, "$HOME is not set") end

--- The absolute profile roots that are searched, in order (for messages).
---@return string[]
function M.roots()
  return vim.tbl_map(function(root) return home() .. "/" .. root.path end, ROOTS)
end

--- The profiles that have a cookie database, in root order and then by name, and a problem for each root or
--- profile that exists but cannot be looked into: an unreadable directory is never taken for "no profile".
---@return user.leetcode.Profile[] profiles
---@return string[] problems
function M.profiles()
  local profiles, problems = {}, {}
  for _, root in ipairs(ROOTS) do
    local dir = home() .. "/" .. root.path
    local handle, err, errname = vim.uv.fs_scandir(dir)
    if handle then
      local names = {}
      for name in vim.uv.fs_scandir_next, handle do
        names[#names + 1] = name
      end
      table.sort(names)
      for _, name in ipairs(names) do
        local stat, stat_err, stat_errname = vim.uv.fs_stat(("%s/%s/%s"):format(dir, name, DATABASE))
        if stat then
          profiles[#profiles + 1] = { browser = root.browser, name = name, dir = dir .. "/" .. name }
        elseif stat_errname ~= "ENOENT" and stat_errname ~= "ENOTDIR" then
          problems[#problems + 1] = stat_err
        end
      end
    elseif errname ~= "ENOENT" then
      problems[#problems + 1] = err
    end
  end
  return profiles, problems
end

-- What tells two moments of the files of a database apart; false for a file that is not there.
local function snapshot(dir)
  local state = {}
  for _, name in ipairs(FILES) do
    local stat, err, errname = vim.uv.fs_stat(dir .. "/" .. name)
    if stat then
      state[name] = ("%d:%d:%d:%d"):format(stat.size, stat.mtime.sec, stat.mtime.nsec, stat.ino)
    elseif errname == "ENOENT" then
      state[name] = false
    else
      error(err, 0)
    end
  end
  return state
end

-- Copies the database files of `profile` into `dir`. True when nothing changed while they were copied, false
-- (and `dir` emptied) when something did: the browser wrote, checkpointed, or opened or closed its log.
local function copy_once(profile, dir)
  local before = snapshot(profile.dir)
  if not before[DATABASE] then error(("%s/%s is gone"):format(profile.dir, DATABASE), 0) end
  local changed = false
  for _, name in ipairs(FILES) do
    if before[name] then
      local copied, err, errname = vim.uv.fs_copyfile(profile.dir .. "/" .. name, dir .. "/" .. name)
      if not copied then
        if errname ~= "ENOENT" then error(err, 0) end
        changed = true
        break
      end
    end
  end
  changed = changed or not vim.deep_equal(before, snapshot(profile.dir))
  if changed then
    for _, name in ipairs(FILES) do
      local removed, err, errname = vim.uv.fs_unlink(dir .. "/" .. name)
      if not removed and errname ~= "ENOENT" then error(err, 0) end
    end
  end
  return not changed
end

-- The rows sqlite3 printed with -json, or nil and why there are none. Never quotes the output or the
-- decoder's message: either could hold a cookie.
local function decode(result)
  local name = "sqlite3"
  if result.code == 124 then return nil, ("%s did not finish within %g s"):format(name, M._timeout_ms / 1000) end
  if result.code ~= 0 or result.signal ~= 0 then
    local said = vim.trim(result.stderr or "")
    return nil, said ~= "" and said or ("%s ended with code %d and signal %d"):format(name, result.code, result.signal)
  end
  -- (-json prints nothing at all for no rows)
  if vim.trim(result.stdout or "") == "" then return {} end
  local decoded, rows = pcall(vim.json.decode, result.stdout, { luanil = { object = true, array = true } })
  if not decoded or type(rows) ~= "table" or not vim.islist(rows) then
    return nil, name .. " gave output that is not JSON"
  end
  return rows
end

-- Runs one statement on the copy `db`; `on_done(rows)` or `on_done(nil, problem)` on the main loop, always.
-- (-safe: the copy is a file anyone with access to the profile could have crafted, and safe mode refuses
-- the statements and functions that reach files or programs outside it.)
local function query(db, sql, on_done)
  local cmd = { "sqlite3", "-noinit", "-batch", "-readonly", "-safe", "-ifexists", "-json", db, sql }
  vim.system(
    cmd,
    { text = true, timeout = M._timeout_ms },
    vim.schedule_wrap(function(result)
      -- A raise here would never reach `on_done`, which deletes the copy. Its text is not passed on: decoding
      -- handles sqlite3's output, which holds cookie values.
      local decoded, rows, problem = pcall(decode, result)
      if not decoded then
        rows, problem = nil, "sqlite3's output could not be decoded"
      end
      on_done(rows, problem)
    end)
  )
end

local function quoted_list(words)
  return table.concat(
    vim.tbl_map(function(word)
      assert(type(word) == "string" and word:find(SAFE_WORD), "not a cookie name or host: " .. vim.inspect(word))
      return "'" .. word .. "'"
    end, words),
    ", "
  )
end

local function check_rows(rows)
  for _, row in ipairs(rows) do
    if type(row) ~= "table" then return false end
    for _, column in ipairs(COLUMNS) do
      if type(row[column.name]) ~= column.type then return false end
    end
  end
  return true
end

-- A new directory only the user can enter, for one copy: in $XDG_RUNTIME_DIR (memory, the user's alone, emptied
-- at logout) when there is one, as the copy holds every site's cookies; else in Neovim's temporary directory.
local function make_copy_dir()
  local runtime = vim.env.XDG_RUNTIME_DIR
  if runtime and vim.fn.isdirectory(runtime) == 1 then
    -- (mkdtemp makes it 0700)
    return assert(vim.uv.fs_mkdtemp(runtime .. "/nvim-leetcode-XXXXXX"))
  end
  local dir = vim.fn.tempname()
  assert(vim.uv.fs_mkdir(dir, PRIVATE_DIR))
  return dir
end

--- Reads the cookies called one of `want.names` set for one of `want.hosts` from a private copy of the cookie
--- database of `profile`. `on_done(rows)` or `on_done(nil, problem)` is called once, always later on the main
--- loop, after the copy is deleted. A problem never holds a cookie value.
---@param profile user.leetcode.Profile
---@param want { names: string[], hosts: string[] }
---@param on_done fun(rows: user.leetcode.CookieRow[]?, problem: string?)
function M.read(profile, want, on_done)
  -- (checked before anything is made: a bad word is the caller's error, raised here)
  local sql = ("SELECT %s FROM moz_cookies WHERE name IN (%s) AND host IN (%s);"):format(
    table.concat(vim.tbl_map(function(column) return column.name end, COLUMNS), ", "),
    quoted_list(want.names),
    quoted_list(want.hosts)
  )

  local dir = make_copy_dir()
  local finished = false
  local function finish(rows, problem)
    assert(not finished, "firefox_cookies.read finished twice")
    finished = true
    if vim.fn.delete(dir, "rf") ~= 0 then
      rows, problem = nil, "could not remove " .. dir
    end
    vim.schedule(function() on_done(rows, problem) end)
  end

  -- Every step below ends in `finish`, so the copy never outlives a raise.
  local function guarded(fn, ...)
    local ran, err = pcall(fn, ...)
    if ran then return end
    if finished then error(err, 0) end
    finish(nil, tostring(err))
  end

  local db = dir .. "/" .. DATABASE
  local function read_rows()
    query(db, sql, function(rows, problem)
      guarded(function()
        if rows and not check_rows(rows) then
          rows, problem = nil, "sqlite3 gave rows of an unexpected shape"
        end
        finish(rows, problem)
      end)
    end)
  end

  guarded(function()
    local consistent = false
    for _ = 1, COPY_TRIES do
      consistent = copy_once(profile, dir)
      if consistent then break end
    end
    if not consistent then return finish(nil, "the cookie database kept changing while it was copied; try again") end
    query(db, "PRAGMA user_version;", function(rows, problem)
      guarded(function()
        if not rows then return finish(nil, problem) end
        local version = rows[1] and rows[1].user_version
        if type(version) ~= "number" then return finish(nil, "sqlite3 gave no schema version") end
        if version ~= M.SCHEMA then
          return finish(
            nil,
            ("its cookie database has schema version %d; this configuration reads only %d (see SCHEMA in lua/user/leetcode/firefox_cookies.lua)"):format(
              version,
              M.SCHEMA
            )
          )
        end
        read_rows()
      end)
    end)
  end)
end

return M
