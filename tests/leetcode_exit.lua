-- :Leet and :Leet exit inside the whole configuration: where :Leet exit leaves you (lua/user/leetcode/exit.lua,
-- plugin.never_standalone) and what the first :Leet of a Neovim installs (the request guards).
--   bash tests/run.sh leetcode_exit
-- Run it after changing those files, and before keeping an update of leetcode.nvim in lazy-lock.json.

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
  ok("LeetCode works in its directory", vim.fn.getcwd() == require("user.leetcode.buffers").home())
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

  local texts = vim.list_extend({ stub.messages() }, notes)
  ok("no notification or message holds a secret", not stub.leaked(texts), stub.leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

vim.fn.delete(base, "rf")
ending = true
harness.finish(run, err)
