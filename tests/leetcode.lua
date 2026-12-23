-- LeetCode inside the whole configuration: the sign-in from the browser's cookies (lua/user/leetcode/,
-- lua/plugins/leetcode.lua), the guards on leetcode.nvim's requests (plugin.guard_requests, errors.lua) and the
-- dashboard's entry for :Leet (lua/plugins/snacks.lua).
--   tests/run.sh leetcode
-- prints "ok: N checks", or what failed and exits with 1. It needs the sqlite3 program. Run it after changing
-- those files, after an update of sqlite3, and before you keep an update of leetcode.nvim in lazy-lock.json:
-- lua/user/leetcode/plugin.lua uses parts of the plugin that are not its API.
-- What it covers, by section: the reader (a private copy of a cookie database that a running browser holds
-- locked, with the newest rows only in its write-ahead log; profiles; schema; sqlite3's failures; cleanup), the
-- choice of a session (pure), the plugin's parts (the button, :Leet cookie browser, the cookie file and its
-- mode, the check with LeetCode, the menu), the flow (every answer the user can get), the requests (W1 the text of
-- every refusal, S1 found quickly, W2 the guards still hold after :Leet exit and :Leet, W3 a submission is sent once,
-- W4 a request that fails before an answer reaches its caller, S8 no retry while Neovim waits, W5 in verify, W6
-- the guards are installed once, S5 before anything else in the plugin's config), and the dashboard entry. That
-- the first :Leet installs them is tests/leetcode_exit.lua's check: here an earlier :Leet has.
-- Left to check by hand: with the network off, :Leet run says "Could not reach LeetCode", and with it back the
-- next run goes out (no "Runner is busy").
-- Nothing here reaches the network, starts a browser or reads a real profile: LeetCode is a stand-in for
-- plenary.curl (tests/leetcode_stub.lua), the browser a stand-in for vim.ui.open, and the profiles are fixtures in
-- a home of their own.
-- Left to check by hand, with the real LibreWolf:
-- - H1. Signed in to LeetCode in a normal tab: :Leet, then b. Signed in within about a second; the message names
--   your account and the profile. `stat -c %a ~/.cache/nvim/leetcode/cookie` prints 600. Run a problem.
-- - H2. Afterwards, `ls "$XDG_RUNTIME_DIR" | grep nvim-leetcode` and `find /tmp/nvim.$USER -name 'cookies.sqlite*'`
--   find nothing.
-- - H3. Sign out in both Neovim and LibreWolf, then press b. The login page opens; time how long after logging
--   in Neovim signs in.
-- - H4-H5. Log in only in a container tab: the container message. Only in a private window: the timeout message.
-- - H6-H7. b twice prints "Stopped". :Leet exit while waiting brings no further messages.
-- - H8. With LibreWolf closed, b starts it on the login page.
-- - H9. s (paste) still signs in.
-- - Signed in, with the session expired in Neovim but renewed in LibreWolf: :Leet cookie browser takes the new
--   one and the menu comes back; with LeetCode signed out in LibreWolf as well, it shows the sign-in page and
--   opens the login page.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local uv = vim.uv
local stub = dofile(here .. "/leetcode_stub.lua")
-- (this test writes, narrows and deletes leetcode.nvim's cookie file in Neovim's cache directory)
stub.refuse_outside_run_sh "leetcode"

local base = assert(uv.fs_realpath(assert(uv.fs_mkdtemp(uv.os_tmpdir() .. "/leetcode-test.XXXXXX"))))
local temp_root = vim.fs.dirname(vim.fn.tempname())
-- $XDG_RUNTIME_DIR for the reader, which makes its copies there: a fixture, so that leftovers are seen.
local runtime = base .. "/runtime"
assert(uv.fs_mkdir(runtime, 448))
vim.env.XDG_RUNTIME_DIR = runtime
--- Whether `path` is in one of the places the reader makes its copies in.
local function in_copy_place(path) return vim.startswith(path, temp_root .. "/") or vim.startswith(path, runtime .. "/") end
local PATH = vim.env.PATH
local NOW_MS = os.time() * 1000
local DAY_MS = 86400000
-- selene: allow(bad_string_escape)
local WEB_ICON = "\u{F059F}" -- nf-md-web

local has = stub.has
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end
local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end
local function mode_of(path)
  local stat = uv.fs_stat(path)
  return stat and ("%o"):format(stat.mode % 512)
end
local function sqlite(db, sql)
  local result = vim.system({ "sqlite3", "-noinit", "-batch", db }, { stdin = sql, text = true }):wait()
  assert(result.code == 0, "sqlite3 failed: " .. (result.stderr or ""))
  return result
end

-- Every value a fixture cookie has is a secret: none may reach a command line or a notification.
local secret, leaked = stub.secret, stub.leaked

------------------------------------------------------------------------------------------------ recorders

-- Every command line started through vim.system, and the mode of a copy's directory when sqlite3 starts on it.
local commands, copy_modes = {}, {}
local system = vim.system
---@diagnostic disable-next-line: duplicate-set-field
vim.system = function(cmd, ...)
  commands[#commands + 1] = table.concat(cmd, " ")
  if cmd[1] == "sqlite3" then
    for _, arg in ipairs(cmd) do
      if in_copy_place(arg) then copy_modes[#copy_modes + 1] = mode_of(vim.fs.dirname(arg)) end
    end
  end
  return system(cmd, ...)
end

-- Every directory a copy was made in, the latest of them, every source outside the fixtures, and a hook for
-- the test.
local copy_dirs, last_copy_dir, foreign_sources, on_copy = {}, nil, {}, nil
local copyfile = uv.fs_copyfile
---@diagnostic disable-next-line: duplicate-set-field
uv.fs_copyfile = function(src, dst, ...)
  if not vim.startswith(src, base .. "/") then foreign_sources[#foreign_sources + 1] = src end
  last_copy_dir = vim.fs.dirname(dst)
  copy_dirs[last_copy_dir] = true
  local result = { copyfile(src, dst, ...) }
  if on_copy then on_copy(src) end
  return unpack(result)
end

--- What is left of the copies of cookie databases: each directory one was made in that still exists, anything
--- in the fixture $XDG_RUNTIME_DIR, and any file of that name in Neovim's temporary directory.
local function copies_left()
  local left = vim.tbl_filter(function(dir) return uv.fs_stat(dir) ~= nil end, vim.tbl_keys(copy_dirs))
  for _, name in ipairs(vim.fn.readdir(runtime)) do
    left[#left + 1] = runtime .. "/" .. name
  end
  -- (`find` also returns its errors, which `list_extend` would take for a range)
  local in_temp = vim.fs.find(
    function(name) return vim.startswith(name, "cookies.sqlite") end,
    { path = temp_root, limit = math.huge }
  )
  return vim.list_extend(left, in_temp)
end

--- How many times sqlite3 has read a copy.
local function reads()
  return #vim.tbl_filter(function(line) return vim.startswith(line, "sqlite3 -noinit -batch -readonly") end, commands)
end

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
local opened = {}
local open_error
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.open = function(what)
  opened[#opened + 1] = what
  if open_error then return nil, open_error end
  return { wait = function() end }
end

------------------------------------------------------------------------------------------------- fixtures

-- moz_cookies as Firefox 153 makes it (schema 17).
local TABLE = [[CREATE TABLE moz_cookies (id INTEGER PRIMARY KEY, originAttributes TEXT NOT NULL DEFAULT '',
  name TEXT, value TEXT, host TEXT, path TEXT, expiry INTEGER, lastAccessed INTEGER, creationTime INTEGER,
  isSecure INTEGER, isHttpOnly INTEGER, inBrowserElement INTEGER DEFAULT 0, sameSite INTEGER DEFAULT 0,
  schemeMap INTEGER DEFAULT 0, isPartitionedAttributeSet INTEGER DEFAULT 0, updateTime INTEGER,
  CONSTRAINT moz_uniqueid UNIQUE (name, host, path, originAttributes));]]

---@param row { [1]: string, [2]: string, [3]: string, expiry: integer?, created: integer?, origin: string? }
local function insert(row)
  return ("INSERT INTO moz_cookies (originAttributes, name, value, host, path, expiry, creationTime) VALUES ('%s', '%s', '%s', '%s', '/', %d, %d);"):format(
    row.origin or "",
    row[1],
    row[2],
    row[3],
    row.expiry or NOW_MS + DAY_MS,
    row.created or NOW_MS * 1000
  )
end

--- A plain cookie database (no browser holds it) at `path`, made anew.
local function make_db(path, rows, version)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.delete(path)
  local sql = { ("PRAGMA user_version=%d;"):format(version or 17), TABLE }
  for _, row in ipairs(rows) do
    sql[#sql + 1] = insert(row)
  end
  sqlite(path, table.concat(sql, "\n"))
end

-- A program called sqlite3 that fails as $FAKE_SQLITE3 says.
local fake_bin = base .. "/fake-bin"
write(fake_bin .. "/sqlite3", {
  "#!/bin/sh",
  [[case "$FAKE_SQLITE3" in]],
  [[  fail) echo 'fake sqlite3: no luck' >&2; exit 1 ;;]],
  [[  garbage) echo "not json $FAKE_SQLITE3_VALUE"; exit 0 ;;]],
  -- (exec: the TERM at the time limit then reaches sleep, which would otherwise hold the pipes open for 5 s)
  [[  slow) exec sleep 5 ;;]],
  "esac",
})
vim.fn.setfperm(fake_bin .. "/sqlite3", "rwxr-xr-x")
local empty_bin = base .. "/empty-bin"
vim.fn.mkdir(empty_bin, "p")

local run, err = xpcall(function()
  ----------------------------------------------------------------------------------------------- reader
  local reader = require "user.leetcode.firefox_cookies"
  local home = base .. "/reader-home"
  vim.env.HOME = home
  local want = { names = { "csrftoken", "LEETCODE_SESSION" }, hosts = { "leetcode.com", ".leetcode.com" } }

  -- A live database as a running Firefox has it: an exclusive lock, the write-ahead log's index in memory (no
  -- -shm) and the LeetCode rows only in the log.
  local live_dir = home .. "/.config/librewolf/librewolf/abc.default-default"
  local live = live_dir .. "/cookies.sqlite"
  vim.fn.mkdir(live_dir, "p")
  local csrf, sess = secret "csrf-reader-1", secret "sess-reader-1"
  local marker = base .. "/live-ready"
  local holder = vim.system({ "sqlite3", "-noinit", "-batch", live }, { stdin = true })
  holder:write(table.concat({
    "PRAGMA locking_mode=EXCLUSIVE;",
    "PRAGMA journal_mode=WAL;",
    "PRAGMA wal_autocheckpoint=0;",
    "PRAGMA user_version=17;",
    TABLE,
    insert { "other", secret "example-value", ".example.com" },
    "PRAGMA wal_checkpoint(TRUNCATE);",
    insert { "csrftoken", csrf, "leetcode.com", created = 1000 },
    insert { "LEETCODE_SESSION", sess, ".leetcode.com", created = 2000 },
    ".once " .. marker,
    "SELECT 'ready';",
    "",
  }, "\n"))
  wait_for("the live fixture", function() return uv.fs_stat(marker) ~= nil end)

  local direct = system({ "sqlite3", "-noinit", "-batch", "-readonly", live, "SELECT 1;" }, { text = true }):wait()
  ok("the fixture is locked as a running browser's", direct.code ~= 0 and has(direct.stderr, "locked"), direct.stderr)
  ok("the fixture has no -shm", uv.fs_stat(live .. "-shm") == nil)
  ok("the fixture has its rows in a -wal", (uv.fs_stat(live .. "-wal") or { size = 0 }).size > 0)
  vim.fn.mkdir(base .. "/main-only", "p")
  assert(copyfile(live, base .. "/main-only/cookies.sqlite"))
  local main_only =
    sqlite(base .. "/main-only/cookies.sqlite", "SELECT count(*) FROM moz_cookies WHERE name = 'csrftoken';")
  ok("the main file alone has no LeetCode rows", vim.trim(main_only.stdout) == "0", main_only.stdout)

  make_db(home .. "/.mozilla/firefox/xyz.default-release/cookies.sqlite", {})
  write(home .. "/.mozilla/firefox/profiles.ini", { "[General]" })
  vim.fn.mkdir(home .. "/.mozilla/firefox/no-cookies", "p")
  vim.fn.mkdir(home .. "/.librewolf", "p")
  vim.fn.setfperm(home .. "/.librewolf", "---------")
  local profiles, problems = reader.profiles()
  ok(
    "profiles() finds the LibreWolf and the Firefox profile",
    #profiles == 2
      and profiles[1].browser == "LibreWolf"
      and profiles[1].name == "abc.default-default"
      and profiles[1].dir == live_dir
      and profiles[2].browser == "Firefox"
      and profiles[2].name == "xyz.default-release",
    vim.inspect(profiles)
  )
  ok(
    "a root it cannot list is reported",
    #problems == 1 and has(problems[1], home .. "/.librewolf"),
    vim.inspect(problems)
  )
  vim.fn.setfperm(home .. "/.librewolf", "rwx------")
  ok(
    "roots() names the four roots",
    #reader.roots() == 4 and reader.roots()[1] == home .. "/.config/librewolf/librewolf"
  )

  --- Reads `profile` and waits for the answer; checks that it comes once and that no copy is left.
  local function read(name, profile, what)
    local answers = {}
    reader.read(
      profile,
      what or want,
      function(rows, problem) answers[#answers + 1] = { rows = rows, problem = problem } end
    )
    wait_for("the reader on " .. name, function() return #answers > 0 end)
    vim.wait(50)
    ok(name .. ": one answer", #answers == 1, #answers)
    ok(name .. ": no copy is left", #copies_left() == 0, vim.inspect(copies_left()))
    return answers[1].rows, answers[1].problem
  end

  local rows, problem = read("the live profile", profiles[1])
  table.sort(rows or {}, function(a, b) return a.name < b.name end)
  ok(
    "the reader gives exactly the two LeetCode rows of the log",
    rows
      and #rows == 2
      and rows[1].name == "LEETCODE_SESSION"
      and rows[1].value == sess
      and rows[1].host == ".leetcode.com"
      and rows[1].creationTime == 2000
      and rows[1].originAttributes == ""
      and rows[2].name == "csrftoken"
      and rows[2].value == csrf
      and rows[2].host == "leetcode.com"
      and rows[2].expiry == NOW_MS + DAY_MS,
    vim.inspect { rows = rows, problem = problem }
  )
  ok(
    "the copy's directory was 0700 when sqlite3 read it",
    #copy_modes == 2 and copy_modes[1] == "700",
    vim.inspect(copy_modes)
  )
  ok(
    "the copy is made in $XDG_RUNTIME_DIR",
    vim.startswith(last_copy_dir or "", runtime .. "/nvim-leetcode-"),
    last_copy_dir
  )
  rows, problem = read("a profile without LeetCode rows", profiles[2])
  ok("no rows are no rows, not a problem", rows and #rows == 0 and problem == nil, vim.inspect { rows, problem })

  -- without a usable $XDG_RUNTIME_DIR, Neovim's temporary directory
  for _, value in ipairs { false, base .. "/no-such-dir" } do
    local name = value and "an $XDG_RUNTIME_DIR that is no directory" or "no $XDG_RUNTIME_DIR"
    vim.env.XDG_RUNTIME_DIR = value or nil
    local modes_before = #copy_modes
    rows, problem = read(name, profiles[1])
    ok(
      name .. ": the copy is made in Neovim's temporary directory, 0700",
      rows
        and #rows == 2
        and vim.startswith(last_copy_dir or "", temp_root .. "/")
        and #copy_modes == modes_before + 2
        and copy_modes[#copy_modes] == "700",
      vim.inspect { problem = problem, dir = last_copy_dir, modes = copy_modes }
    )
  end
  vim.env.XDG_RUNTIME_DIR = runtime

  local s18 = { browser = "Firefox", name = "s18", dir = base .. "/s18" }
  make_db(s18.dir .. "/cookies.sqlite", {}, 18)
  rows, problem = read("schema 18", s18)
  ok(
    "schema 18 is refused, naming 18 and 17",
    not rows and has(problem, "version 18") and has(problem, "only 17"),
    problem
  )

  vim.env.PATH = fake_bin .. ":" .. PATH
  vim.env.FAKE_SQLITE3, vim.env.FAKE_SQLITE3_VALUE = "fail", sess
  rows, problem = read("a failing sqlite3", profiles[1])
  ok("sqlite3's error is the problem", not rows and problem == "fake sqlite3: no luck", problem)
  vim.env.FAKE_SQLITE3 = "garbage"
  rows, problem = read("output that is not JSON", profiles[1])
  ok(
    "output that is not JSON is a fixed problem",
    not rows and problem == "sqlite3 gave output that is not JSON",
    problem
  )
  vim.env.FAKE_SQLITE3 = "slow"
  reader._timeout_ms = 300
  local started = uv.hrtime()
  rows, problem = read("a sqlite3 that hangs", profiles[1])
  local took_ms = (uv.hrtime() - started) / 1e6
  ok("a sqlite3 that hangs is stopped", not rows and problem == "sqlite3 did not finish within 0.3 s", problem)
  ok("a sqlite3 that hangs is answered soon after its time limit", took_ms < 2000, took_ms)
  reader._timeout_ms = 5000
  vim.env.PATH, vim.env.FAKE_SQLITE3, vim.env.FAKE_SQLITE3_VALUE = PATH, nil, nil

  -- decoding raises, with a cookie value in its error
  local islist = vim.islist
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.islist = function(t)
    if has(debug.getinfo(2, "S").source, "firefox_cookies.lua") then error("stand-in decoder: " .. sess) end
    return islist(t)
  end
  rows, problem = read("a decoder that raises", profiles[1])
  vim.islist = islist
  ok(
    "a decoder that raises is a fixed problem, without the value",
    not rows and problem == "sqlite3's output could not be decoded",
    problem
  )

  -- the browser writes while every copy is made
  local touched = 0
  on_copy = function(src)
    if src == live_dir .. "/cookies.sqlite" then
      touched = touched + 1
      assert(uv.fs_utime(src, NOW_MS / 1000 + touched, NOW_MS / 1000 + touched))
    end
  end
  rows, problem = read("a database that keeps changing", profiles[1])
  on_copy = nil
  ok(
    "a database that keeps changing is given up after 3 tries",
    not rows and has(problem, "kept changing") and touched == 3,
    problem
  )

  local function temp_entries() return #vim.fn.readdir(temp_root) + #vim.fn.readdir(runtime) end
  local entries_before = temp_entries()
  local raised = pcall(reader.read, profiles[1], { names = { "x' OR 1=1 --" }, hosts = want.hosts }, function() end)
  ok("a name that is not a word is refused before anything is made", not raised and temp_entries() == entries_before)
  holder:write(nil)
  holder:wait(5000)

  ----------------------------------------------------------------------------------------------- choice
  local session = require "user.leetcode.session"
  local A = { browser = "LibreWolf", name = "a", dir = "/a" }
  local B = { browser = "Firefox", name = "b", dir = "/b" }
  local LATER = NOW_MS + DAY_MS
  local function row(name, value, opts)
    opts = opts or {}
    return {
      name = name,
      value = value,
      host = name == "csrftoken" and "leetcode.com" or ".leetcode.com",
      expiry = opts.expiry or LATER,
      creationTime = opts.created or 1,
      originAttributes = opts.origin or "",
    }
  end
  local function choose(results, rejected) return session.choose(results, NOW_MS, rejected or {}) end

  local found, why = choose { { profile = A, rows = { row("csrftoken", "c1"), row("LEETCODE_SESSION", "s1") } } }
  ok(
    "a usable session gives the exact Cookie string",
    found and found.cookie == "csrftoken=c1; LEETCODE_SESSION=s1" and found.value == "s1" and found.profile == A,
    vim.inspect { found, why }
  )
  found, why = choose {
    { profile = A, rows = { row("csrftoken", "c1"), row("LEETCODE_SESSION", "s1", { expiry = NOW_MS }) } },
  }
  ok("an expired session: expired", not found and why == "expired", why)
  local where
  found, why, where = choose {
    { profile = A, rows = { row("csrftoken", "c1"), row("LEETCODE_SESSION", "s1", { expiry = NOW_MS }) } },
    { profile = B, rows = { row("csrftoken", "c2") } },
  }
  ok(
    "expired names only the profiles whose session expired",
    why == "expired" and vim.deep_equal(where, { A }),
    vim.inspect { why, where }
  )
  found, why = choose {
    {
      profile = A,
      rows = {
        row("csrftoken", "c1", { origin = "^userContextId=1" }),
        row("LEETCODE_SESSION", "s1", { origin = "^userContextId=1" }),
        row("csrftoken", "c2"),
      },
    },
  }
  ok("a session only in a container tab: container", not found and why == "container", why)
  found, why = choose {
    { profile = A, rows = { row("csrftoken", "c1"), row("LEETCODE_SESSION", "s1", { origin = "^partitionKey=x" }) } },
  }
  ok("a partitioned session is not usable and not a container's: absent", not found and why == "absent", why)
  found, why = choose { { profile = A, rows = { row("LEETCODE_SESSION", "s1") } } }
  ok("no csrftoken: absent", not found and why == "absent", why)
  found, why = choose { { profile = A, rows = {} } }
  ok("no rows: absent", not found and why == "absent", why)
  found = choose({
    {
      profile = A,
      rows = { row("csrftoken", "c1"), row("LEETCODE_SESSION", "s1", { created = 9 }), row("LEETCODE_SESSION", "s2") },
    },
  }, { s1 = true })
  ok("a refused session is passed over", found and found.value == "s2", vim.inspect(found))
  found = choose {
    { profile = A, rows = { row("csrftoken", "c1"), row("LEETCODE_SESSION", "s1", { created = 5 }) } },
    { profile = B, rows = { row("csrftoken", "c2"), row("LEETCODE_SESSION", "s2", { created = 7 }) } },
  }
  ok(
    "the newest session across profiles wins, with its own profile's csrftoken",
    found and found.cookie == "csrftoken=c2; LEETCODE_SESSION=s2" and found.profile == B,
    vim.inspect(found)
  )
  found = choose {
    { profile = A, rows = { row("LEETCODE_SESSION", "s1", { created = 9 }) } },
    { profile = B, rows = { row("csrftoken", "c2"), row("LEETCODE_SESSION", "s2", { created = 7 }) } },
  }
  ok("both cookies come from one profile", found and found.profile == B, vim.inspect(found))
  for _, value in ipairs { "a]b", "~x~", "!", "#$%&'()*+-./09:<=>?@AZ[^_`az{|}" } do
    found = choose { { profile = A, rows = { row("csrftoken", value), row("LEETCODE_SESSION", value) } } }
    ok(("%q is a cookie value"):format(value), found and found.value == value, vim.inspect(found))
  end
  for _, value in ipairs { 'a"b', "a\\b", "a,b", "a;b", "a b", "a\tb", "a\r\nb", "a\127b", "\200" } do
    local _, why_bad, bad_in =
      choose { { profile = A, rows = { row("csrftoken", "c1"), row("LEETCODE_SESSION", value) } } }
    ok(("%q is not a cookie value"):format(value), why_bad == "malformed" and vim.deep_equal(bad_in, { A }), why_bad)
    _, why_bad = choose { { profile = A, rows = { row("csrftoken", value), row("LEETCODE_SESSION", "s1") } } }
    ok(("%q is not a csrftoken"):format(value), why_bad == "malformed", why_bad)
  end
  ok("session.hosts", vim.deep_equal(session.hosts "com", { "leetcode.com", ".leetcode.com" }))
  ok("session.login_url", session.login_url "com" == "https://leetcode.com/accounts/login/")

  ----------------------------------------------------------------------------------------------- plugin
  -- LeetCode: every request leetcode.nvim makes goes through plenary.curl's table, and none leaves Neovim. What
  -- the check of a session gets is `lc.says.auth`: a named answer, "silent" (never an answer), "held" (an answer
  -- the test gives later, through `lc.release`) or "raise" (plenary's error on a failed start, which quotes the
  -- Cookie header).
  local lc = stub.install()
  local function auth_requests() return lc.of "auth" end

  -- non-standalone, as from a session with a file open: a listed buffer that is not the current one
  vim.cmd.badd(base .. "/a.txt")
  local reads_before_leet = reads()
  local tabs = #vim.api.nvim_list_tabpages()
  vim.cmd "Leet"
  ok("leetcode.nvim runs non-standalone: :Leet opened a tab page", #vim.api.nvim_list_tabpages() == tabs + 1)
  local plugin = require "user.leetcode.plugin"
  local cache = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  ok("cookie_path() is leetcode.nvim's file in the test's cache", plugin.cookie_path() == cache, plugin.cookie_path())
  ok("not signed in at the start", not plugin.signed_in())
  ok("domain() is com", plugin.domain() == "com")
  local signin_flow = require "user.leetcode"

  local function menu() return _G._Lc_state.menu end
  local function lines() return vim.api.nvim_buf_get_lines(menu().bufnr, 0, -1, false) end
  local function line_of(text)
    for i, line in ipairs(lines()) do
      if has(line, text) then return i, line end
    end
  end
  local function shown(title) return line_of(title) ~= nil end
  local function bad_hooks()
    return vim.tbl_filter(function(n) return has(n.msg, "bad hook") end, notes)
  end
  local function browser_buttons()
    return #vim.tbl_filter(function(line) return has(line, "Sign in (By Browser)") end, lines())
  end
  local browser_at, browser_line = line_of "Sign in (By Browser)"
  local cookie_at, exit_at = line_of "Sign in (By Cookie)", line_of "Exit"
  ok(
    "the browser button is above the cookie button and Exit",
    browser_at and cookie_at and exit_at and browser_at < cookie_at and cookie_at < exit_at,
    table.concat(lines(), "\n")
  )
  ok("the browser button has its icon", has(browser_line, WEB_ICON), browser_line)
  ok("plugin.COOKIE_BUTTON is the cookie button's label", line_of(plugin.COOKIE_BUTTON) == cookie_at)
  local map = vim.fn.maparg("b", "n", false, true)
  ok("b is mapped in the menu's buffer", map.buffer == 1 and vim.api.nvim_get_current_buf() == menu().bufnr)
  local signin = require "leetcode-ui.group.page.signin"
  local list =
    vim.tbl_filter(function(item) return item.class and item.class.name == "LeetMenuButtons" end, signin._.items)[1]
  local ours = list._.items[1]
  ok("b presses sign_in", ours._.opts.sc == "b" and ours._.opts.on_press == signin_flow.sign_in)
  ok(
    "the cookie button still prompts for a cookie",
    list._.items[2]._.opts.on_press == require("leetcode.command").cookie_prompt
  )
  local cookie_commands = require("leetcode.command").commands.cookie
  ok(
    ":Leet cookie browser calls sign_in",
    cookie_commands.browser and cookie_commands.browser[1] == signin_flow.sign_in
  )
  ok(
    ":Leet cookie completes browser",
    vim.tbl_contains(require("leetcode.command").complete("", "Leet cookie "), "browser"),
    vim.inspect(require("leetcode.command").complete("", "Leet cookie "))
  )
  table.remove(list._.items, 1)
  ok(
    "a button on a key in use is refused",
    not pcall(plugin.add_button, "signin", 1, { text = "x", icon = "x", key = "s", on_press = function() end })
  )
  table.insert(list._.items, 1, ours)

  -- A second :Leet, with a cookie file that a paste made (0644) and that LeetCode does not take.
  write(cache, { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-pasted", secret "sess-pasted") })
  vim.fn.setfperm(cache, "rw-r--r--")
  lc.says.auth = "403"
  vim.cmd "Leet exit"
  wait_for("the menu to close", function() return not vim.api.nvim_buf_is_valid(menu().bufnr) end)
  tabs = #vim.api.nvim_list_tabpages()
  vim.cmd "Leet"
  ok("the second :Leet is non-standalone as well", #vim.api.nvim_list_tabpages() == tabs + 1)
  ok(":Leet makes the cookie file 0600", mode_of(cache) == "600", mode_of(cache))
  wait_for("the sign-in page", function() return shown "Sign in (By Cookie)" end)
  ok("after :Leet exit and :Leet, one browser button", browser_buttons() == 1, table.concat(lines(), "\n"))
  ok("no bad hook", #bad_hooks() == 0, vim.inspect(bad_hooks()))
  ok(":Leet reads no browser's cookies and opens no page", reads() == reads_before_leet and #opened == 0)
  vim.fn.delete(cache)

  -- A :Leet whose cookie file cannot be narrowed, with the button and the command to be added again.
  write(cache, { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-unnarrowed", secret "sess-unnarrowed") })
  table.remove(list._.items, 1)
  cookie_commands.browser = nil
  local chmod = uv.fs_chmod
  ---@diagnostic disable-next-line: duplicate-set-field
  uv.fs_chmod = function(path, ...)
    if path == cache then return nil, "EPERM: stand-in chmod" end
    return chmod(path, ...)
  end
  local bad_hooks_before = #bad_hooks()
  vim.cmd "Leet exit"
  wait_for("the menu to close", function() return not vim.api.nvim_buf_is_valid(menu().bufnr) end)
  vim.cmd "Leet"
  uv.fs_chmod = chmod
  wait_for("the sign-in page", function() return shown "Sign in (By Cookie)" end)
  ok(
    "a chmod that fails still leaves the button and the command",
    browser_buttons() == 1 and cookie_commands.browser and cookie_commands.browser[1] == signin_flow.sign_in,
    table.concat(lines(), "\n")
  )
  ok(
    "and its error is shown",
    #bad_hooks() == bad_hooks_before + 1 and has(bad_hooks()[#bad_hooks()].msg, "EPERM: stand-in chmod"),
    vim.inspect(bad_hooks())
  )
  -- (the only bad hook the test makes on purpose)
  local expected_bad_hooks = #bad_hooks()
  vim.fn.delete(cache)

  -- the cookie file
  write(cache, { "old" })
  vim.fn.setfperm(cache, "rw-r--r--")
  local stored = ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-plugin-1", secret "sess-plugin-1")
  ok("store() succeeds", plugin.store(stored) == nil)
  ok("store() leaves the file 0600, over a 0644 one", mode_of(cache) == "600", mode_of(cache))
  ok("leetcode.nvim reads what store() wrote", require("leetcode.cache.cookie").read() == stored)
  ok("holds() knows it", plugin.holds(stored) and not plugin.holds "csrftoken=a; LEETCODE_SESSION=b")
  ok("store() refuses what leetcode.nvim cannot parse", plugin.store "nothing" ~= nil)
  vim.fn.setfperm(cache, "rw-r--r--")
  plugin.protect_cookie_file()
  ok("protect_cookie_file() makes it 0600", mode_of(cache) == "600", mode_of(cache))

  --- verify(), and its answer
  local errors = require "user.leetcode.errors"
  local function verify(says, timeout)
    lc.says.auth = says
    local got = {}
    plugin.verify(timeout or 1000, function(...) got[#got + 1] = { n = select("#", ...), ... } end)
    local name = "verify " .. vim.inspect(says)
    wait_for(name, function() return #got > 0 end, 3000)
    vim.wait(50)
    ok(name .. ": one answer", #got == 1, #got)
    return unpack(got[1], 1, got[1].n)
  end
  local answer, reason, status = verify { status = 403, body = vim.json.encode { error = stub.MARK } }
  ok(
    "verify: a 403 failed, with its status and a fixed reason, without LeetCode's words",
    answer == "failed"
      and has(reason, "LeetCode or Cloudflare refused the request (HTTP 403)")
      and not has(reason, stub.MARK)
      and status == 403,
    vim.inspect { answer, reason, status }
  )
  ok("verify: a failure keeps the file", uv.fs_stat(cache) ~= nil)
  answer, reason = verify "raise"
  ok(
    "W5 verify: plenary's error on a failed start is a fixed reason",
    answer == "failed" and reason == errors.START_FAILED,
    vim.inspect { answer, reason }
  )
  answer, reason, status = verify { fail = 7 }
  ok(
    "W5 verify: a curl failure fails at once with curl's reason, not by the timeout",
    answer == "failed" and reason == errors.curl_failure(7) and status == nil,
    vim.inspect { answer, reason, status }
  )
  answer = verify("silent", 300)
  ok("verify: no answer is a timeout", answer == "timeout", answer)
  answer = verify "ok"
  ok("verify: ok", answer == "ok" and plugin.signed_in(), answer)
  plugin.start_session()
  ok("start_session() shows the menu", shown "Menu" and not shown "Sign in (By Cookie)")
  answer, reason = verify "refused"
  ok(
    "verify: refused, with the plugin's reason",
    answer == "refused" and reason == "Cookie expired?",
    vim.inspect { answer, reason }
  )
  ok("verify: refused deleted the file and the session", uv.fs_stat(cache) == nil and not plugin.signed_in())
  plugin.show_signin()
  ok("show_signin() shows the sign-in page", shown "Sign in (By Cookie)" and not shown "Problems")

  ------------------------------------------------------------------------------------------------- flow
  local cmd = require "leetcode.command"
  home = base .. "/flow-home"
  vim.env.HOME = home
  signin_flow._timing = { poll_ms = 1000, wait_ms = 2500, check_ms = 1500 }
  local db = home .. "/.config/librewolf/librewolf/main.default/cookies.sqlite"
  local FROM = "LibreWolf (profile main.default)"
  local LOGIN = "https://leetcode.com/accounts/login/"
  local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

  local mark, opened_mark, auth_mark, read_mark = 0, 0, 0, 0
  --- The messages of the sign-in since the case began.
  local function said()
    return vim.tbl_filter(function(n) return n.title == "LeetCode sign-in" end, vim.list_slice(notes, mark + 1))
  end
  local function last_said() return said()[#said()] or {} end
  local function wait_said(text, level)
    wait_for(("a message with %q"):format(text), function()
      local last = last_said()
      return has(last.msg, text) and (level == nil or last.level == level)
    end, 6000)
    return last_said().msg
  end
  local function new_auth() return vim.list_slice(auth_requests(), auth_mark + 1) end
  local function new_opened() return vim.list_slice(opened, opened_mark + 1) end

  --- Starts a case signed out, with LeetCode answering `says`, more than a second after the last stored cookie
  --- (plugin.MIN_STORE_INTERVAL_MS).
  local function case(says)
    if plugin.signed_in() then cmd.sign_out() end
    cmd.delete_cookie()
    lc.says.auth = says or "ok"
    vim.wait(1100)
    mark, opened_mark, auth_mark, read_mark = #notes, #opened, #auth_requests(), reads()
  end
  local function press_b()
    cmd.menu()
    local key = vim.fn.maparg("b", "n", false, true)
    assert(key.buffer == 1 and key.callback, "b is not mapped in the menu")
    key.callback()
  end
  --- Whether no cookie database is read for `ms`.
  local function reads_stop(ms)
    local reads_before = reads()
    vim.wait(ms or 1500)
    return reads() == reads_before
  end
  local made = 0
  --- A session in the fixture profile, with values of its own; returns its Cookie string.
  local function browser_has(opts)
    opts = opts or {}
    made = made + 1
    local c, s = secret(("csrf-flow-%d"):format(made)), opts.session or secret(("sess-flow-%d"):format(made))
    make_db(db, {
      { "csrftoken", c, "leetcode.com", origin = opts.origin },
      { "LEETCODE_SESSION", s, ".leetcode.com", expiry = opts.expiry, created = made, origin = opts.origin },
    })
    return ("csrftoken=%s; LEETCODE_SESSION=%s"):format(c, s)
  end

  -- 1. no profile
  case()
  press_b()
  local msg = wait_said("No LibreWolf or Firefox profile", ERROR)
  ok("flow: no profile names the roots", has(msg, home .. "/.config/librewolf/librewolf"), msg)

  -- 2. no sqlite3
  vim.fn.mkdir(vim.fs.dirname(db), "p")
  browser_has()
  case()
  vim.env.PATH = empty_bin
  press_b()
  vim.env.PATH = PATH
  wait_said("needs the sqlite3 program", ERROR)
  ok("flow: without sqlite3 nothing is read", reads() == read_mark)

  -- 3. a usable session
  case()
  local expected = browser_has()
  press_b()
  msg = wait_said("Signed in to LeetCode", INFO)
  ok(
    "flow: the message names the account and the profile",
    has(msg, "Signed in to LeetCode as stand-in with the session from " .. FROM),
    msg
  )
  ok("flow: signed in, the menu shows", plugin.signed_in() and shown "Problems")
  ok(
    "flow: LeetCode got the browser's cookie",
    #new_auth() == 1 and new_auth()[1].cookie == expected,
    vim.inspect(new_auth())
  )
  ok("flow: no browser opened", #new_opened() == 0, vim.inspect(new_opened()))
  ok("flow: the stored cookie is 0600", mode_of(cache) == "600", mode_of(cache))

  -- 4. expired, then signed in on the login page
  case()
  browser_has { expiry = NOW_MS - 1000 }
  press_b()
  msg = wait_said("has expired", INFO)
  ok("flow: expired opens the login page", vim.deep_equal(new_opened(), { LOGIN }), vim.inspect(new_opened()))
  ok(
    "flow: the wait says how to stop, however it was started",
    has(msg, "every 1 s for 2.5 s")
      and has(msg, "press b on the sign-in page or run :Leet cookie browser again to stop")
      and has(msg, "normal window"),
    msg
  )
  expected = browser_has()
  msg = wait_said("Signed in to LeetCode", INFO)
  ok("flow: the session from the login page signs in", plugin.signed_in() and new_auth()[1].cookie == expected)
  ok("flow: after signing in, nothing is read", reads_stop(2000))

  -- 5. only in a container tab, then stopped
  case()
  browser_has { origin = "^userContextId=2" }
  press_b()
  wait_said("only in a container tab", INFO)
  press_b()
  wait_said("Stopped waiting", INFO)
  ok("flow: stopped, nothing is read", reads_stop())
  ok("flow: the container's session is not checked", #new_auth() == 0)

  -- 6. nothing appears
  case()
  make_db(db, {})
  press_b()
  msg = wait_said("has no LeetCode session", INFO)
  ok("flow: absent names the profile", has(msg, FROM), msg)
  msg = wait_said("No LeetCode sign-in appeared", ERROR)
  ok("flow: the timeout tells what to do", has(msg, "private") and has(msg, "Sign in (By Cookie)"), msg)
  ok("flow: after the timeout, nothing is read", reads_stop())

  -- The waits of cases 7 to 7c put a session in the browser well inside the wait for one.
  signin_flow._timing.wait_ms = 6000

  -- 7. refused at the first look, then a new session
  case "refused"
  local refused = browser_has()
  press_b()
  msg = wait_said("LeetCode refused the session", INFO)
  ok("flow: refused names the profile and the reason", has(msg, FROM) and has(msg, "Cookie expired?"), msg)
  ok("flow: refused opens the login page", vim.deep_equal(new_opened(), { LOGIN }))
  vim.wait(1500)
  ok("flow: a refused session is not checked again", #new_auth() == 1, #new_auth())
  lc.says.auth = "ok"
  expected = browser_has()
  wait_said("Signed in to LeetCode", INFO)
  ok(
    "flow: the new session is checked and signs in",
    #new_auth() == 2 and new_auth()[1].cookie == refused and new_auth()[2].cookie == expected
  )

  -- 7b. refused at the first look, and the new session as well
  case "refused"
  browser_has()
  press_b()
  wait_said("LeetCode refused the session from " .. FROM, INFO)
  browser_has()
  msg = wait_said("LeetCode refused the new session as well", ERROR)
  ok("flow: a second refusal gives the reason and ends", has(msg, "Cookie expired?") and reads_stop(), msg)

  -- 7c. nothing at the first look, then a session that is refused
  case "refused"
  make_db(db, {})
  press_b()
  wait_said("has no LeetCode session", INFO)
  browser_has()
  msg = wait_said("LeetCode refused the", ERROR)
  ok(
    "flow: a first refusal while waiting names the profile, not a new session",
    has(msg, "LeetCode refused the session from " .. FROM) and not has(msg, "as well") and reads_stop(),
    msg
  )
  signin_flow._timing.wait_ms = 2500

  -- 8. LeetCode answers 403
  case "403"
  browser_has()
  press_b()
  msg = wait_said("LeetCode could not check the session", ERROR)
  ok("flow: a 403 gives its status", has(msg, "(HTTP 403)"), msg)
  ok("flow: a 403 opens no browser and reads no more", #new_opened() == 0 and reads_stop())
  ok("flow: a 403 is asked once", #new_auth() == 1, #new_auth())
  ok("flow: after a 403 the cookie is kept", uv.fs_stat(cache) ~= nil)

  -- 8b. LeetCode fails, quoting part of the session in its answer
  case "quoting"
  local part = browser_has():match("LEETCODE_SESSION=(.*)"):sub(2)
  lc.answers.quoting = { status = 400, body = vim.json.encode { error = "server says " .. part } }
  press_b()
  msg = wait_said("LeetCode could not check the session", ERROR)
  ok(
    "flow: a failed check gives the status, never LeetCode's text",
    has(msg, "(HTTP 400)") and not has(msg, "server says") and not has(msg, part),
    msg
  )

  -- 9. LeetCode does not answer; b while it checks; then a new attempt
  case "silent"
  browser_has()
  press_b()
  wait_for("the check", function() return #new_auth() == 1 end)
  press_b()
  wait_said("still checking", INFO)
  msg = wait_said("did not answer within 1.5 s", ERROR)
  ok("flow: no answer warns that a late one still counts", has(msg, "Should it answer later"), msg)
  lc.says.auth = "ok"
  press_b()
  wait_said("Signed in to LeetCode", INFO)
  ok("flow: after no answer, b starts afresh", plugin.signed_in() and #new_auth() == 2)

  -- 10. :Leet exit while waiting
  case()
  make_db(db, {})
  press_b()
  wait_said("has no LeetCode session", INFO)
  local messages = #said()
  vim.cmd "Leet exit"
  wait_for("the menu to close", function() return not vim.api.nvim_buf_is_valid(menu().bufnr) end)
  ok("flow: :Leet exit stops the waiting", reads_stop() and #said() == messages, vim.inspect(said()))
  vim.cmd "Leet"
  wait_for("the sign-in page", function() return shown "Sign in (By Browser)" end)

  -- 11. signed in another way (a paste) while waiting
  case()
  make_db(db, {})
  press_b()
  wait_said("has no LeetCode session", INFO)
  messages = #said()
  ok(
    "flow: a paste signs in meanwhile",
    require("leetcode.cache.cookie").set(
      ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "c-paste", secret "s-paste")
    ) == nil
  )
  ok("flow: then the waiting stops, silently", reads_stop() and #said() == messages, vim.inspect(said()))

  -- 12. plenary raises, quoting the Cookie header
  case "raise"
  browser_has()
  press_b()
  msg = wait_said("LeetCode could not check the session", ERROR)
  ok("flow: plenary's error is not shown", has(msg, "could not start its request"), msg)
  ok("flow: after plenary's error, nothing is read", reads_stop())

  -- 13. :Leet cookie browser while signed in
  case()
  browser_has()
  press_b()
  wait_said("Signed in to LeetCode", INFO)
  vim.wait(1100)
  mark, auth_mark = #notes, #auth_requests()
  expected = browser_has()
  vim.cmd "Leet cookie browser"
  wait_said("Signed in to LeetCode", INFO)
  ok("flow: :Leet cookie browser takes a new session while signed in", new_auth()[1].cookie == expected)
  vim.wait(1100)
  mark, opened_mark = #notes, #opened
  lc.says.auth = "refused"
  browser_has()
  vim.cmd "Leet cookie browser"
  msg = wait_said("LeetCode refused the session", INFO)
  ok(
    "flow: refused while signed in shows the sign-in page",
    not plugin.signed_in() and shown "Sign in (By Browser)" and not shown "Problems",
    table.concat(lines(), "\n")
  )
  ok("flow: and opens the login page", vim.deep_equal(new_opened(), { LOGIN }))
  vim.cmd "Leet cookie browser"
  wait_said("Stopped waiting", INFO)
  ok("flow: :Leet cookie browser again stops it", reads_stop())

  -- 14. a value no cookie can have
  case()
  browser_has { session = secret "sess with space" }
  press_b()
  msg = wait_said("characters a cookie cannot have", ERROR)
  ok("flow: a bad value names the profile and is not checked", has(msg, FROM) and #new_auth() == 0, msg)

  -- 15. the login page does not open
  case()
  make_db(db, {})
  open_error = "no handler for it"
  press_b()
  msg = wait_said("The login page did not open", ERROR)
  open_error = nil
  ok("flow: then the address is given", has(msg, "no handler for it") and has(msg, LOGIN), msg)
  wait_for("a look after that", function() return reads() > read_mark + 2 end)
  press_b()
  wait_said("Stopped waiting", INFO)

  -- 16. another profile cannot be read
  case()
  make_db(db, {})
  make_db(home .. "/.mozilla/firefox/new.default/cookies.sqlite", {}, 18)
  press_b()
  wait_said("has no LeetCode session", INFO)
  local warned = vim.tbl_filter(function(note) return note.level == WARN end, said())
  ok(
    "flow: the profile not read is named, once",
    #warned == 1 and has(warned[1].msg, "Firefox (profile new.default)") and has(warned[1].msg, "version 18"),
    vim.inspect(warned)
  )
  press_b()
  wait_said("Stopped waiting", INFO)
  vim.fn.delete(home .. "/.mozilla", "rf")

  -- 17. the cookie cannot be stored
  case()
  browser_has()
  vim.fn.setfperm(vim.fs.dirname(cache), "r-x------")
  press_b()
  msg = wait_said("Could not store the session", ERROR)
  vim.fn.setfperm(vim.fs.dirname(cache), "rwx------")
  ok("flow: a store that fails is not checked", #new_auth() == 0, msg)

  -- 18. a paste replaces the cookie while LeetCode checks the browser's
  case "held"
  browser_has()
  press_b()
  wait_for("the check", function() return #new_auth() == 1 end)
  vim.fn.writefile({ ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "c-paste-2", secret "s-paste-2") }, cache)
  lc.release "ok"
  msg = wait_said("was not used", WARN)
  ok("flow: a cookie replaced during the check is not announced", #said() == 1, vim.inspect(said()))

  -- 19. looks too close together for the plugin's cache
  case()
  make_db(db, {})
  signin_flow._timing.poll_ms = plugin.MIN_STORE_INTERVAL_MS - 1
  ok("flow: poll_ms below MIN_STORE_INTERVAL_MS is refused", not pcall(signin_flow.sign_in) and reads() == read_mark)
  signin_flow._timing.poll_ms = 1000
  press_b()
  wait_said("has no LeetCode session", INFO)
  press_b()
  wait_said("Stopped waiting", INFO)

  -- 20. a step raises an error that quotes the cookie
  case()
  local raising = browser_has()
  local store = plugin.store
  ---@diagnostic disable-next-line: duplicate-set-field
  plugin.store = function(cookie)
    error(("stand-in store refuses %s, %s"):format(cookie, raising:match "LEETCODE_SESSION=(.*)"))
  end
  press_b()
  msg = wait_said("failed on an unexpected error", ERROR)
  plugin.store = store
  ok(
    "flow: an unexpected error is shown with its traceback, its cookie values hidden",
    has(msg, "stand-in store refuses <cookie value>, <cookie value>") and has(msg, "stack traceback"),
    msg
  )
  ok("flow: no message of it holds a value", not leaked(vim.tbl_map(function(n) return n.msg end, said())))
  ok("flow: the attempt that raised has ended", reads_stop())
  press_b()
  wait_said("Signed in to LeetCode", INFO)
  ok("flow: after an unexpected error, b starts afresh", plugin.signed_in())

  -- 21. leetcode.nvim keeps no account name
  case "nameless"
  browser_has()
  press_b()
  msg = wait_said("failed on an unexpected error", ERROR)
  ok(
    "flow: plugin.lua's error that leetcode.nvim changed reaches the user",
    has(msg, "leetcode.nvim changed: it keeps no account name"),
    msg
  )

  ok("flow: no bad hook", #bad_hooks() == expected_bad_hooks, vim.inspect(bad_hooks()))

  --------------------------------------------------------------------------------------------- requests
  -- The request guards (plugin.guard_requests), through leetcode.nvim's own request functions. Each answer the
  -- stand-in gives here carries stub.MARK where LeetCode or curl could put something private.
  local api_utils = require "leetcode.api.utils"
  local urls = require "leetcode.api.urls"
  local interpreter = require "leetcode.api.interpreter"
  local MARK = stub.MARK
  local WEBSITE = "submit on the website: <Leader>Ly copies the code, <Leader>Lo opens the problem."
  local ENDPOINT = "/stand-in/"
  write(cache, { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-requests", secret "sess-requests") })

  --- A request `start(callback)` makes, answered `says` for its kind; its one answer.
  local function ask(name, kind, says, start)
    lc.says[kind] = says
    local got = {}
    start(function(...) got[#got + 1] = { ... } end)
    wait_for(name, function() return #got > 0 end)
    vim.wait(50)
    ok(name .. ": one answer", #got == 1, #got)
    return got[1][1], got[1][2]
  end
  local function get(name, says)
    return ask(name, ENDPOINT, says, function(callback) api_utils.get(ENDPOINT, { callback = callback }) end)
  end
  local function submit(name, says)
    return ask(
      name,
      "submit",
      says,
      function(callback) interpreter.fetch(urls.submit:format "two-sum", { body = "{}", callback = callback }) end
    )
  end
  local function count(text, piece) return select(2, text:gsub(vim.pesc(piece), "")) end

  -- W1: every refusal gets its fixed text
  local W1 = {
    { "401", { status = 401, body = MARK }, { "LeetCode did not accept the session (HTTP 401). Sign in again" } },
    {
      "a Cloudflare challenge, by its header",
      { status = 403, headers = { "Set-Cookie: x=" .. MARK, "CF-Mitigated: challenge" }, body = MARK },
      { "Cloudflare asked for a browser check (HTTP 403)", WEBSITE },
    },
    {
      "a Cloudflare challenge, by its page",
      { status = 403, body = "<title>Just a moment...</title>" .. MARK },
      { "Cloudflare asked for a browser check (HTTP 403)", WEBSITE },
    },
    {
      "a Cloudflare block",
      { status = 403, body = "<h1>Sorry, you have been blocked</h1>" .. MARK },
      { "Cloudflare blocked the request (HTTP 403)", WEBSITE },
    },
    {
      "a refused CSRF token",
      { status = 403, body = "<h1>CSRF verification failed.</h1>" .. MARK },
      { "LeetCode refused the request's CSRF token (HTTP 403). Sign in again" },
    },
    { "499", { status = 499, body = MARK }, { "LeetCode refused the request's CSRF token (HTTP 499)" } },
    {
      "another 403",
      { status = 403, body = vim.json.encode { error = MARK } },
      { "LeetCode or Cloudflare refused the request (HTTP 403). If signing in again", WEBSITE },
    },
    { "429", { status = 429, body = MARK }, { "LeetCode asks to slow down (HTTP 429)" } },
    { "502", { status = 502, body = MARK }, { "LeetCode had a server error (HTTP 502). Try again later." } },
    {
      "404",
      { status = 404, body = vim.json.encode { error = MARK } },
      { "LeetCode refused the request (HTTP 404)." },
    },
    {
      "a success that is no JSON",
      { status = 200, body = "<html>" .. MARK },
      { "LeetCode's answer was not what leetcode.nvim expects (HTTP 200)", "<Leader>Lo opens the problem" },
    },
  }
  for _, w1 in ipairs(W1) do
    local name, says, pieces = unpack(w1)
    local _, request_err = get("W1 " .. name, says)
    local text = request_err and request_err.msg
    ok(
      ("W1 %s: a fixed text, without LeetCode's words (else leetcode.nvim changed: utils.handle_res is not called through its table)"):format(
        name
      ),
      vim.iter(pieces):all(function(piece) return has(text, piece) end) and not has(text, MARK),
      text
    )
  end

  -- S1: classifying is quick on a header line of 100 KB of spaces (plenary calls back inside a libuv callback,
  -- which would hold up Neovim), and searches only the start of a body for markers
  local website = { copy = "<Leader>Ly", open = "<Leader>Lo" }
  local spaces = (" "):rep(100000)
  for _, s1 in ipairs {
    { "a challenge header with 100 KB of spaces after it", "CF-Mitigated: challenge" .. spaces, true },
    { "a header value with 100 KB of spaces inside", "CF-Mitigated: challenge" .. spaces .. "x", false },
  } do
    local name, line, challenge = unpack(s1)
    local classify_start = uv.hrtime()
    local text = errors.classify(403, { line }, "", website)
    local ms = (uv.hrtime() - classify_start) / 1e6
    ok(("S1 %s: classified in under 100 ms"):format(name), ms < 100, ms)
    ok(
      ("S1 %s: %s"):format(name, challenge and "a challenge" or "no challenge"),
      has(text, "Cloudflare asked for a browser check") == challenge,
      text
    )
  end
  local far = errors.classify(403, {}, ("x"):rep(1000000) .. "you have been blocked", website)
  ok(
    "S1 a marker a megabyte into a body is not searched for",
    has(far, "LeetCode or Cloudflare refused the request (HTTP 403)"),
    far
  )

  -- W3: a submission is sent once
  local submits = #lc.of "submit"
  local _, request_err = submit("W3 submit, 500", { status = 500, body = MARK })
  vim.wait(200)
  ok(
    "W3 a submission that met a server error is sent once (else leetcode.nvim changed: utils.curl is not called through its table)",
    #lc.of "submit" == submits + 1,
    #lc.of "submit" - submits
  )
  local submit_500 = request_err and request_err.msg
  ok(
    "W3 and its text says it may have been recorded",
    has(submit_500, "LeetCode had a server error (HTTP 500)") and vim.endswith(submit_500, errors.MAYBE_RECORDED),
    submit_500
  )
  local runs = #lc.of "interpret"
  _, request_err = ask(
    "W3 run, 500",
    "interpret",
    { status = 500, body = MARK },
    function(callback) interpreter.fetch(urls.interpret:format "two-sum", { body = "{}", callback = callback }) end
  )
  ok("W3 a run that met a server error is retried, as leetcode.nvim does", #lc.of "interpret" == runs + 6)
  ok("W3 and its text has no note", not has(request_err.msg, errors.MAYBE_RECORDED), request_err.msg)
  _, request_err = submit("W3 submit, curl 28", { fail = 28 })
  ok(
    "W3 a submission whose answer did not come in time may have been recorded",
    request_err.msg == errors.curl_failure(28) .. errors.MAYBE_RECORDED,
    request_err.msg
  )
  _, request_err = submit("W3 submit, curl 6", { fail = 6 })
  ok("W3 one that never left has no note", request_err.msg == errors.curl_failure(6), request_err.msg)
  _, request_err = submit("W3 submit, failed start", "raise")
  ok("W3 nor one that never started", request_err.msg == errors.START_FAILED, request_err.msg)
  -- S4: the guards know a submission by the fixed parts of its endpoint, whatever the slug holds
  local odd_endpoint = urls.submit:format "two/sum"
  submits = #lc.of "submit"
  ask(
    "S4 submit with a / in the slug, 500",
    "submit",
    { status = 500, body = MARK },
    function(callback) interpreter.fetch(odd_endpoint, { body = "{}", callback = callback }) end
  )
  vim.wait(200)
  local odd = lc.of("submit")[submits + 1]
  ok(
    "S4 a submission whose slug holds a / is sent once, with curl's time limit",
    #lc.of "submit" == submits + 1 and odd.endpoint == odd_endpoint and vim.tbl_contains(odd.raw or {}, "--max-time"),
    vim.inspect(
      vim.tbl_map(function(req) return { req.endpoint, req.raw } end, vim.list_slice(lc.of "submit", submits + 1))
    )
  )

  -- W4: a request that fails before LeetCode answers reaches its caller
  _, request_err = get("W4 a curl failure", { fail = 56 })
  ok(
    "W4 a curl failure reaches the caller, with curl's text",
    request_err.code == 56 and request_err.msg == errors.curl_failure(56),
    vim.inspect(request_err)
  )
  ok("W4 curl's text names the failure", has(errors.curl_failure(56), "the connection broke off"))
  _, request_err = get("W4 a failed start", "raise")
  ok(
    "W4 a failed start reaches the caller, with a fixed text",
    request_err.code == errors.START_FAILED_CODE and request_err.msg == errors.START_FAILED,
    vim.inspect(request_err)
  )
  local function get_now(says)
    lc.says[ENDPOINT] = says
    local ran, res, now_err = pcall(api_utils.get, ENDPOINT)
    return ran, res, now_err
  end
  for _, sync_case in ipairs {
    { "a failed start", "raise", errors.REQUEST_FAILED },
    { "plenary's time limit, which quotes the Cookie", "timeout", errors.REQUEST_FAILED },
    { "a curl failure", { fail = 7 }, errors.curl_failure(7) },
    {
      "a success that is no JSON",
      { status = 200, body = "<html>" .. MARK },
      errors.unreadable(200, website),
    },
  } do
    local name, says, text = unpack(sync_case)
    local ran, res, now_err = get_now(says)
    ok(
      ("W4 without a callback, %s: nothing raised, its fixed text"):format(name),
      ran and res == nil and now_err and now_err.msg == text,
      vim.inspect { ran, res, now_err }
    )
  end
  -- S8: a server error is not retried while Neovim waits (leetcode.nvim would send it five more times)
  local sent = #lc.of(ENDPOINT)
  local ran, res, now_err = get_now { status = 500, body = MARK }
  ok(
    "S8 without a callback, a server error is sent once, nothing raised, its fixed text (else leetcode.nvim changed: utils.curl is not called through its table)",
    ran
      and #lc.of(ENDPOINT) == sent + 1
      and now_err
      and now_err.msg == "LeetCode had a server error (HTTP 500). Try again later.",
    vim.inspect { ran, #lc.of(ENDPOINT) - sent, now_err and now_err.msg }
  )
  ran, res, now_err = get_now { status = 200, body = [[{"data":1}]] }
  ok("W4 without a callback, an answer still arrives", ran and res and res.data == 1 and now_err == nil)
  interpreter.check("x1", function() end)
  wait_for("the check", function() return #lc.of "check" > 0 end)
  local function limited(req)
    return table.concat(req.raw or {}, " "):find("--max-time " .. plugin.REQUEST_MAX_S, 1, true) ~= nil
  end
  local judged = vim.list_extend(vim.list_extend(lc.of "submit", lc.of "interpret"), lc.of "check")
  ok(
    "W4 runs, submissions and checks have curl's time limit",
    #judged > 0 and vim.iter(judged):all(limited),
    vim.inspect(vim.tbl_map(function(req) return req.raw end, judged))
  )
  ok(
    "W4 once, also when retried",
    vim.iter(judged):all(function(req) return count(table.concat(req.raw, " "), "--max-time") == 1 end)
  )
  ok("W4 other requests have none", not vim.iter(vim.list_extend(lc.of(ENDPOINT), lc.of "auth")):any(limited))

  -- W2 and W6: the guards still hold after a new start, installed once
  local guarded_curl = api_utils.curl
  write(cache, { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-start", secret "sess-start") })
  lc.says.auth = "raise"
  vim.cmd "Leet exit"
  wait_for("the menu to close", function() return not vim.api.nvim_buf_is_valid(menu().bufnr) end)
  local restarted, start_err = pcall(vim.cmd, "Leet")
  ok("W2 after :Leet exit and :Leet, the menu's first request failing to start raises nothing", restarted, start_err)
  local function told(text)
    return vim.iter(notes):any(function(note) return note.msg == text end)
  end
  vim.wait(3000, function() return told(errors.START_FAILED) end, 10)
  ok("W2 and the menu tells it with a fixed text", told(errors.START_FAILED), vim.inspect(notes[#notes]))
  ok("W6 after :Leet exit and :Leet, utils.curl is guarded once", api_utils.curl == guarded_curl)
  _, request_err = submit("W6 submit, 500", { status = 500, body = MARK })
  ok("W6 the text is the same", request_err.msg == submit_500, request_err.msg)
  ok(
    "W6 its note comes once",
    count(request_err.msg, errors.MAYBE_RECORDED) == 1 and count(request_err.msg, "server error") == 1
  )
  lc.says.auth = "ok"

  -- S5: the plugin's config installs the guards before anything that may raise after an update of the plugin
  local spec = require("lazy.core.config").plugins["leetcode.nvim"]
  local calls = {}
  local real_guard, real_standalone, real_leetcode =
    plugin.guard_requests, plugin.never_standalone, package.loaded.leetcode
  plugin.guard_requests = function() calls[#calls + 1] = "guard_requests" end
  plugin.never_standalone = function() calls[#calls + 1] = "never_standalone" end
  package.loaded.leetcode = {
    setup = function()
      calls[#calls + 1] = "setup"
      error("stand-in: leetcode.nvim changed", 0)
    end,
  }
  local configured = pcall(spec.config, spec, {})
  plugin.guard_requests, plugin.never_standalone, package.loaded.leetcode = real_guard, real_standalone, real_leetcode
  ok(
    "S5 the plugin's config guards the requests first, so a raise after that leaves them guarded",
    not configured and vim.deep_equal(calls, { "guard_requests", "setup" }),
    vim.inspect(calls)
  )

  ok("no message holds a secret", not leaked { stub.messages() }, leaked { stub.messages() })

  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))

  -------------------------------------------------------------------------------------------- dashboard
  ok(":Leet is a command", vim.fn.exists ":Leet" == 2)
  local snacks_opts =
    require("lazy.core.plugin").values(require("lazy.core.config").plugins["snacks.nvim"], "opts", false)
  local dashboard_keys = vim.tbl_get(snacks_opts, "dashboard", "preset", "keys") or {}
  local entries = vim.tbl_filter(function(key) return key.action == ":Leet" end, dashboard_keys)
  local entry = entries[1]
  ok(
    "the dashboard has one entry for :Leet",
    #entries == 1 and entry.desc == "LeetCode  " and vim.fn.strdisplaywidth(entry.icon) == 1,
    vim.inspect(entries)
  )
  -- (which key is the user's choice; that no other entry has it is not)
  ok(
    "no other entry of the dashboard has its key",
    entry and #vim.tbl_filter(function(key) return key.key == entry.key end, dashboard_keys) == 1,
    vim.inspect(dashboard_keys)
  )

  ------------------------------------------------------------------------------------------------- end
  ok("no copy is left", #copies_left() == 0, vim.inspect(copies_left()))
  ok(
    "every copy's directory was 0700 when sqlite3 read it",
    #copy_modes > 2 and #vim.tbl_filter(function(mode) return mode ~= "700" end, copy_modes) == 0,
    vim.inspect(copy_modes)
  )
  ok("no copy is made of a file outside the fixtures", #foreign_sources == 0, vim.inspect(foreign_sources))
  ok("no command line holds a cookie value", not leaked(commands), leaked(commands))
  ok("no notification holds a cookie value", not leaked(vim.tbl_map(function(n) return n.msg end, notes)))
end, debug.traceback)

vim.fn.delete(base, "rf")
harness.finish(run, err)
