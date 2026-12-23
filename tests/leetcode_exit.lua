-- :Leet and :Leet exit inside the whole configuration: where the exit leaves you (exit.lua), the request guards of the
-- first :Leet (plugin.lua), the working directories (directory.lua) and AstroNvim's sessions (sessions.lua).
--   bash tests/run.sh leetcode_exit
-- Run it after changing those files, and before keeping an update of leetcode.nvim or AstroNvim in lazy-lock.json.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
-- (leetcode.nvim writes its solution files and cache in Neovim's data and cache directories)
stub.refuse_outside_run_sh "leetcode_exit"
local api = vim.api
local base = assert(vim.uv.fs_realpath(assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/leetcode-exit.XXXXXX"))))

-- leetcode.nvim's exit from a standalone start is `qa!`, which would end this test with 0 as if it had passed.
local ending = false
api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    if ending then return end
    vim.fn.delete(base, "rf")
    io.stderr:write "Neovim quit before the test ended: leetcode.nvim's exit ran qa!\n"
    vim.cmd "cquit 1"
  end,
})

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg) notes[#notes + 1] = msg end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end

local lc = stub.install()
lc.says.question = "question"

local run, err = xpcall(function()
  local plugin = require "user.leetcode.plugin"
  local function file(name)
    local path = base .. "/" .. name
    vim.fn.writefile({ name }, path)
    return path
  end
  local function tabs() return #api.nvim_list_tabpages() end
  local function filetype() return vim.bo[api.nvim_get_current_buf()].filetype end
  local function open_problem()
    require "leetcode-ui.question"(stub.problem_entry "todo"):mount()
    wait_for("the problem", function() return #_G._Lc_state.questions == 1 end)
  end
  --- :Leet exit, or `how` to leave, and the wait until leetcode.nvim has closed everything of its own.
  ---@param how? fun()
  local function leet_exit(how)
    local menu_buf = plugin.menu_buffer()
    if how then
      how()
    else
      vim.cmd "Leet exit"
    end
    wait_for(
      "LeetCode to close",
      function()
        return not api.nvim_buf_is_valid(menu_buf) and #_G._Lc_state.questions == 0 and plugin.tab_kind(0) == nil
      end
    )
    -- (the dashboard is drawn a loop turn after the plugin's closes)
    vim.wait(50)
  end

  -- From the dashboard, with a problem open (a headless Neovim shows none at startup: the test draws it)
  local dashboard = api.nvim_get_current_buf()
  require("snacks").dashboard.open { buf = dashboard, win = api.nvim_get_current_win() }
  ok("the test starts on the dashboard", filetype() == "snacks_dashboard", filetype())
  local origin = api.nvim_get_current_tabpage()
  -- the first :Leet, with a session whose check fails to start (plenary's error quotes the Cookie header)
  local errors = require "user.leetcode.errors"
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile(
    { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(stub.secret "csrf-exit", stub.secret "sess-exit") },
    cookie_file
  )
  lc.says.auth = "raise"
  local started, start_err = pcall(vim.cmd, "Leet")
  ok(
    "the first :Leet's first request failing to start raises nothing (else the guards did not come with it: lua/plugins/leetcode.lua, or leetcode.nvim's start no longer calls leetcode.config.setup through its table)",
    started,
    start_err
  )
  vim.wait(3000, function() return vim.tbl_contains(notes, errors.START_FAILED) end, 10)
  ok("and the menu tells it with a fixed text", vim.tbl_contains(notes, errors.START_FAILED), vim.inspect(notes))
  vim.fn.delete(cookie_file)
  lc.says.auth = "ok"
  ok("from the dashboard :Leet opens a tab of its own", tabs() == 2 and api.nvim_get_current_tabpage() ~= origin)
  -- (after `nvim +Leet` the plugin's start on VimEnter comes after that :Leet)
  local menu = _G._Lc_state.menu
  -- (an error in an autocommand's callback is reported as a message, not raised to the caller)
  vim.v.errmsg = ""
  local entered, enter_err = pcall(api.nvim_exec_autocmds, "VimEnter", { group = "leetcode_start", modeline = false })
  ok("a VimEnter after :Leet raises nothing", entered and vim.v.errmsg == "", enter_err or vim.v.errmsg)
  ok(
    "and mounts no second menu",
    _G._Lc_state.menu == menu and tabs() == 2 and plugin.menu_buffer() == menu.bufnr,
    vim.inspect { tabs(), _G._Lc_state.menu == menu }
  )
  ok(
    "plugin.start_tab() is the dashboard's tab (else leetcode.nvim changed: it no longer starts through leetcode.should_skip)",
    plugin.start_tab() == origin
  )
  open_problem()
  ok("the problem has a tab of its own", tabs() == 3 and plugin.tab_kind(0) == "problem")
  local problems = plugin.open_problems()
  ok(
    "open_problems() lists it",
    #problems == 1
      and problems[1].slug == "two-sum"
      and problems[1].lang == "python3"
      and problems[1].link == "https://leetcode.com/problems/two-sum/"
      and problems[1].tabpage == api.nvim_get_current_tabpage()
      and problems[1].winid == api.nvim_get_current_win()
      and problems[1].bufnr == api.nvim_get_current_buf(),
    vim.inspect(problems)
  )
  leet_exit()
  ok(
    ":Leet exit from the dashboard leaves one tab, the dashboard's",
    tabs() == 1 and api.nvim_get_current_tabpage() == origin,
    tabs()
  )
  ok("which still shows the dashboard", filetype() == "snacks_dashboard", filetype())
  ok("and nothing is open in LeetCode", #plugin.open_problems() == 0)

  -- From a file in the first of two tabs (closing LeetCode's tab, right of it, would show the second)
  local a, b = file "a.txt", file "b.txt"
  vim.cmd.edit(a)
  vim.cmd.tabnew(b)
  vim.cmd.tabfirst()
  local a_tab, cwd = api.nvim_get_current_tabpage(), vim.fn.getcwd()
  vim.cmd "Leet"
  open_problem()
  vim.cmd "Leet menu"
  leet_exit()
  ok(
    ":Leet exit returns to the file's tab",
    api.nvim_get_current_tabpage() == a_tab and api.nvim_buf_get_name(0) == a,
    api.nvim_buf_get_name(0)
  )
  ok("and to its working directory", vim.fn.getcwd() == cwd, vim.fn.getcwd())
  ok("and LeetCode's tabs are gone", tabs() == 2, tabs())

  -- The tab :Leet was run from closed meanwhile, another one left
  vim.cmd "Leet"
  api.nvim_set_current_tabpage(a_tab)
  vim.cmd "tabclose"
  vim.cmd "Leet menu"
  leet_exit()
  ok(
    "with the start's tab closed, :Leet exit goes to another tab outside LeetCode",
    tabs() == 1 and api.nvim_buf_get_name(0) == b,
    api.nvim_buf_get_name(0)
  )

  -- The tab :Leet was run from closed meanwhile, no other one left
  vim.cmd "Leet"
  open_problem()
  api.nvim_set_current_tabpage(plugin.start_tab())
  vim.cmd "tabclose"
  vim.cmd "Leet menu"
  leet_exit()
  ok("with no tab outside LeetCode left, :Leet exit leaves one tab", tabs() == 1, tabs())
  ok("which shows the dashboard", filetype() == "snacks_dashboard", filetype())
  ok("in the global directory", vim.fn.haslocaldir(-1, 0) == 0 and vim.fn.getcwd() == cwd, vim.fn.getcwd())
  local messages = stub.messages()
  ok("and no window failed to close", not stub.has(messages, "E444"), messages)

  -- A single modified buffer, which leetcode.nvim's standalone start would delete
  vim.cmd.edit(b)
  local edited = api.nvim_get_current_buf()
  for _, info in ipairs(vim.fn.getbufinfo { buflisted = 1 }) do
    if info.bufnr ~= edited then api.nvim_buf_delete(info.bufnr, { force = true }) end
  end
  api.nvim_buf_set_lines(edited, 0, -1, false, { "unsaved" })
  ok(
    "the case has one listed buffer, current and modified",
    #vim.fn.getbufinfo { buflisted = 1 } == 1 and vim.bo[edited].modified,
    vim.inspect(vim.tbl_map(function(info) return info.name end, vim.fn.getbufinfo { buflisted = 1 }))
  )
  vim.cmd "Leet"
  vim.wait(100)
  ok(
    ":Leet keeps a single modified buffer and its edits",
    api.nvim_buf_is_valid(edited)
      and vim.bo[edited].modified
      and api.nvim_buf_get_lines(edited, 0, -1, false)[1] == "unsaved"
  )
  -- (left through the menu's Exit, its keys qa, which call what :Leet exit calls)
  vim.cmd "Leet menu"
  local exit_key = vim.fn.maparg("qa", "n", false, true)
  ok("the menu's Exit is on qa", exit_key.buffer == 1 and exit_key.callback ~= nil, vim.inspect(exit_key))
  leet_exit(exit_key.callback)
  ok("and the menu's Exit returns to it", api.nvim_get_current_buf() == edited)
  vim.bo[edited].modified = false

  --------------------------------------------------------------------------------- the working directories
  local function subdirectory(name)
    local path = base .. "/" .. name
    vim.fn.mkdir(path)
    return path
  end
  local before, tab_own, win_own = subdirectory "before", subdirectory "tab", subdirectory "window"
  --- The global directories that `fn`, leetcode.nvim's start or exit, sets, in order: the plugin's own and then the
  --- one plugin.lua sets to undo it.
  local function set_by(fn)
    local set, directories = api.nvim_set_current_dir, {}
    ---@diagnostic disable-next-line: duplicate-set-field
    api.nvim_set_current_dir = function(directory)
      directories[#directories + 1] = directory
      set(directory)
    end
    fn()
    api.nvim_set_current_dir = set
    return directories
  end
  local function right_directories(name, global)
    local wrong = stub.wrong_directories(global)
    ok(name .. ": LeetCode's tabs work in its directory, every other tab in the global one", wrong == "", wrong)
  end
  --- The tabs and windows that have a directory of their own, as "<tab>:<directory>" and "<tab>.<window>:<directory>".
  local function own_directories()
    local own = {}
    for number, tab in ipairs(api.nvim_list_tabpages()) do
      if vim.fn.haslocaldir(-1, number) == 1 then own[#own + 1] = number .. ":" .. vim.fn.getcwd(-1, number) end
      for i, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
        if vim.fn.haslocaldir(win, number) == 1 then
          own[#own + 1] = ("%d.%d:%s"):format(number, i, vim.fn.getcwd(win, number))
        end
      end
    end
    return table.concat(own, " ")
  end

  vim.cmd "silent! tabonly"
  vim.cmd "silent! only"
  vim.cmd.edit(a)
  vim.cmd.cd(before)
  local a_win = api.nvim_get_current_win()
  a_tab = api.nvim_get_current_tabpage()
  local home = vim.uv.fs_realpath(require("user.leetcode.buffers").home())
  local directories = set_by(function() vim.cmd "Leet" end)
  ok(
    "leetcode.nvim makes its storage directory the global one before its enter hooks (else leetcode.nvim changed: plugin.restore_global_directory has nothing to undo)",
    vim.deep_equal(directories, { home, before }),
    vim.inspect(directories)
  )
  ok("the menu's tab is current, in LeetCode's directory", vim.fn.getcwd() == home, vim.fn.getcwd())
  right_directories("after :Leet", before)
  open_problem()
  ok("a problem's tab is current, in LeetCode's directory", vim.fn.getcwd() == home, vim.fn.getcwd())
  right_directories("a problem opened from the menu", before)

  vim.fn.writefile({ "notes" }, home .. "/notes.txt")
  vim.cmd "tabedit notes.txt"
  ok(
    "a relative name in a LeetCode tab's :tabedit is one in LeetCode's directory",
    api.nvim_buf_get_name(0) == home .. "/notes.txt",
    api.nvim_buf_get_name(0)
  )
  right_directories("a tab opened from a LeetCode tab", before)
  vim.cmd "bwipeout"

  _G._Lc_state.questions[1]:unmount()
  wait_for("the problem to close", function() return #_G._Lc_state.questions == 0 end)
  api.nvim_set_current_win(a_win)
  vim.cmd.lcd(win_own)
  open_problem()
  local in_problem = api.nvim_tabpage_list_wins(0)
  local elsewhere = vim.tbl_filter(function(win) return vim.fn.getcwd(win) ~= home end, in_problem)
  ok(
    "a problem opened from a window with a directory of its own: every window of its tab is in LeetCode's",
    #in_problem > 1 and #elsewhere == 0,
    vim.inspect { in_problem, elsewhere }
  )
  api.nvim_win_call(a_win, function() vim.cmd "lcd!" end)
  right_directories("a problem opened from an ordinary tab", before)

  vim.cmd "Leet menu"
  vim.cmd "quit"
  api.nvim_set_current_win(a_win)
  vim.cmd "Leet menu"
  ok("the menu, closed, opens again in a tab of its own", plugin.tab_kind(0) == "menu" and vim.fn.getcwd() == home)
  right_directories("a menu opened again", before)

  -- (a window the user opened keeps the problem's tab open without the problem)
  local problem = plugin.open_problems()[1]
  local problem_tab = problem.tabpage
  api.nvim_set_current_win(problem.winid)
  vim.cmd "belowright new"
  local mine = api.nvim_get_current_win()
  api.nvim_win_close(problem.winid, true)
  wait_for("the problem to close", function() return #_G._Lc_state.questions == 0 end)
  vim.wait(50)
  ok("the tab outlives its problem", api.nvim_win_is_valid(mine) and plugin.tab_kind(problem_tab) == nil)
  right_directories("a tab that outlives its problem", before)
  api.nvim_win_close(mine, true)

  api.nvim_set_current_win(a_win)
  local moved = subdirectory "moved"
  vim.cmd.cd(moved)
  right_directories("after a :cd in an ordinary tab", moved)
  open_problem()
  vim.cmd "belowright new"
  vim.cmd "Leet menu"
  vim.cmd "belowright new"
  leet_exit()
  ok("(the user's windows keep the menu's and the problem's tab open)", tabs() == 3, tabs())
  ok("after :Leet exit no tab has a directory of its own", own_directories() == "", own_directories())
  ok("the user's :cd stays", vim.fn.getcwd(-1, -1) == moved, vim.fn.getcwd(-1, -1))
  vim.cmd "tabonly"

  vim.cmd.cd(before)
  vim.cmd.tcd(tab_own)
  vim.cmd "split"
  vim.cmd.lcd(win_own)
  local own_before = own_directories()
  vim.cmd "Leet"
  ok(":Leet leaves a tab's and a window's own directories", own_directories() == own_before .. " 2:" .. home)
  local global = vim.fn.getcwd(-1, -1)
  ok("and starts from the global one, not from the window's", global == before, global)
  directories = set_by(leet_exit)
  ok(
    "leetcode.nvim ends its exit in the directory of the window :Leet was run from (else leetcode.nvim changed: plugin.keep_directories has nothing to undo)",
    vim.deep_equal(directories, { win_own, before }),
    vim.inspect(directories)
  )
  ok(":Leet exit leaves the tab's and the window's own too", own_directories() == own_before, own_directories())
  global = vim.fn.getcwd(-1, -1)
  ok("and the global one is the one before :Leet", global == before, global)
  vim.cmd "close"
  vim.cmd "tcd!"

  -- (left in the menu's tab, with the menu current: its window closes after the leave hooks)
  local other_own = subdirectory "other-window"
  vim.cmd.lcd(win_own)
  vim.cmd "Leet"
  vim.cmd "belowright new"
  local kept_win = api.nvim_get_current_win()
  vim.cmd.tcd(tab_own)
  vim.cmd.lcd(other_own)
  api.nvim_win_close(a_win, true)
  api.nvim_set_current_win(assert(plugin.menu_window()))
  ok("(the menu's tab is the only one left)", tabs() == 1, tabs())
  leet_exit()
  ok("(its window is gone, the user's is left)", tabs() == 1 and api.nvim_get_current_win() == kept_win, tabs())
  ok(
    ":Leet exit from the menu keeps the directories the user gave its tab and another window there",
    own_directories() == ("1:%s 1.1:%s"):format(tab_own, other_own),
    own_directories()
  )
  global = vim.fn.getcwd(-1, -1)
  ok("and the global one", global == before, global)
  vim.cmd "lcd!"
  vim.cmd "tcd!"
  vim.cmd.edit(a)
  a_win = api.nvim_get_current_win()

  vim.cmd "Leet"
  open_problem()
  vim.cmd "belowright new"
  vim.cmd.tcd(tab_own)
  local q = _G._Lc_state.questions[1]
  api.nvim_set_current_win(q.winid)
  q:change_lang "python"
  wait_for("the other language", function() return q.lang == "python" end)
  vim.wait(50)
  ok("a directory the user gives a problem's tab stays as its language changes", vim.fn.getcwd() == tab_own)
  leet_exit()
  ok("and through :Leet exit", tabs() == 2 and own_directories() == "2:" .. tab_own, own_directories())
  vim.cmd "tabonly"

  ------------------------------------------------------------------------------------------------ sessions
  --- What AstroNvim saves as Neovim exits now. (tests/harness.lua has switched the saving off, for this Neovim's
  --- own exit.)
  local function sessions_saved()
    local session_dirs = { vim.fn.stdpath "data" .. "/session", vim.fn.stdpath "data" .. "/dirsession" }
    for _, dir in ipairs(session_dirs) do
      vim.fn.delete(dir, "rf")
    end
    local config = require("astrocore").config.sessions
    config.autosave = { last = true, cwd = true }
    api.nvim_exec_autocmds("VimLeavePre", { group = "resession_auto_save", modeline = false })
    config.autosave = { last = false, cwd = false }
    local saved = {}
    for _, dir in ipairs(session_dirs) do
      for name in vim.fs.dir(dir) do
        saved[#saved + 1] = vim.fs.basename(dir) .. "/" .. name
      end
    end
    return table.concat(saved, " ")
  end
  local both = "session/Last Session.json dirsession/" .. before:gsub("/", "_") .. ".json"
  local saved = sessions_saved()
  ok("without LeetCode, AstroNvim saves the last session and the directory's", saved == both, saved)
  vim.cmd "Leet"
  open_problem()
  saved = sessions_saved()
  ok("with a problem's tab current it saves none", saved == "", saved)
  vim.cmd "Leet menu"
  saved = sessions_saved()
  ok("nor with the menu's", saved == "", saved)
  api.nvim_set_current_win(a_win)
  saved = sessions_saved()
  ok("nor with an ordinary tab's", saved == "", saved)
  require("astrocore").reload()
  saved = sessions_saved()
  ok("nor after :AstroReload", saved == "", saved)
  leet_exit()
  saved = sessions_saved()
  ok("after :Leet exit it saves both again", saved == both, saved)

  -- leetcode.nvim failing between its change of the directory and its enter hooks
  local Menu = require "leetcode-ui.renderer.menu"
  local mount = Menu.mount
  Menu.mount = function() error("stand-in for a failed start", 0) end
  local mounted, mount_err = pcall(vim.cmd, "Leet")
  Menu.mount = mount
  ok(
    "(the start failed, with the global directory changed)",
    not mounted and stub.has(mount_err, "stand-in for a failed start") and vim.fn.getcwd(-1, -1) == home,
    mount_err
  )
  open_problem()
  saved = sessions_saved()
  ok("after a start that failed it saves none with a problem's tab current", saved == "", saved)
  api.nvim_set_current_win(a_win)
  saved = sessions_saved()
  ok("nor with an ordinary tab's", saved == "", saved)
  leet_exit()
  global = vim.fn.getcwd(-1, -1)
  ok(":Leet exit then goes back to the directory before :Leet", global == before and own_directories() == "", global)
  saved = sessions_saved()
  ok("and it saves both again", saved == both, saved)

  -- AstroNvim's options without the autocommand the guard wraps, given to this configuration's own
  local astro_opts = vim
    .iter(dofile(vim.fn.stdpath "config" .. "/lua/plugins/leetcode.lua"))
    :find(function(spec) return spec[1] == "AstroNvim/astrocore" end).opts
  --- The notifications as Neovim starts with AstroNvim's autocommands `autocmds`.
  local function told_with(autocmds)
    local count = #notes
    astro_opts(nil, { autocmds = autocmds, sessions = { ignore = { dirs = {} } } })
    return vim.list_slice(notes, count + 1)
  end
  local CHANGED = "^AstroNvim changed: .*sessions would be saved while LeetCode runs"
  local callback = function() end
  for name, autocmds in pairs {
    ["no such entry"] = {},
    ["an empty one"] = { resession_auto_save = {} },
    ["one without a callback"] = {
      resession_auto_save = { { event = "VimLeavePre", callback = callback }, { event = "VimLeavePre", command = "x" } },
    },
  } do
    local told = told_with(autocmds)
    ok(("%s: told once at startup"):format(name), #told == 1 and told[1]:find(CHANGED) ~= nil, vim.inspect(told))
  end
  local told = told_with { resession_auto_save = { { event = "VimLeavePre", callback = callback } } }
  ok("the entry as it is: nothing told", #told == 0, vim.inspect(told))
  local available = require("astrocore").is_available
  ---@diagnostic disable-next-line: duplicate-set-field
  require("astrocore").is_available = function(name) return name ~= "resession.nvim" and available(name) end
  told = told_with {}
  require("astrocore").is_available = available
  ok("resession.nvim disabled: nothing told", #told == 0, vim.inspect(told))

  local texts = vim.list_extend({ stub.messages() }, notes)
  ok("no notification or message holds a secret", not stub.leaked(texts), stub.leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

vim.fn.delete(base, "rf")
ending = true
harness.finish(run, err)
