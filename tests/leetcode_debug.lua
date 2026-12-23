-- <Leader>LX inside the whole configuration (lua/user/leetcode/localrun/debug.lua, anchor.lua and the lines of
-- lua/plugins/dap.lua that register it): a testcase of a solution debugged with nvim-dap, nvim-dap-view and the real
-- debugpy of Mason; where the session stops, what a restart runs, what F5 offers, how the testcase panel makes room,
-- and that no way of closing the problem leaves a session, a process or a window behind.
--   tests/run.sh leetcode_debug
-- prints "ok: N checks", or what failed and exits with 1. Run it after changing those files, and after updating
-- leetcode.nvim, nvim-dap, nvim-dap-python, nvim-dap-view or debugpy. Nothing here reaches the network: LeetCode is
-- the stand-in of tests/leetcode_stub.lua.
-- Left to check by hand: the look of the debugger's window under a problem, and stepping with the keys.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
stub.refuse_outside_run_sh "leetcode_debug"
local has, secret, leaked = stub.has, stub.secret, stub.leaked
local api = vim.api

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
local function told_since(mark)
  return table.concat(vim.tbl_map(function(note) return note.msg end, vim.list_slice(notes, mark + 1)), "\n")
end
local function wait_for(what, cond, ms)
  assert(vim.wait(ms or 20000, cond, 20), "timed out waiting for " .. what .. "; told:\n" .. told_since(0))
end
local function settle(ms) vim.wait(ms or 60) end

local lc = stub.install()
lc.says.question = "by_slug"
local OTHER = stub.question_like { id = "2", frontend_id = "2", title = "Other", title_slug = "other" }
lc.questions["other"] = OTHER

local run, err = xpcall(function()
  local plugin = require "user.leetcode.plugin"
  local panel = require "user.leetcode.panel"
  local debugger = require "user.leetcode.localrun.debug"
  local collect = require "user.leetcode.localrun.collect"

  vim.o.lines, vim.o.columns = 50, 160
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile({ ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf", secret "sess") }, cookie_file)
  -- a .env of the working directory is none of a solution's
  local elsewhere = vim.fs.joinpath(vim.fn.stdpath "cache", "elsewhere")
  vim.fn.mkdir(elsewhere, "p")
  vim.fn.writefile({ "LEETCODE_TEST_ENV=read" }, elsewhere .. "/.env")

  local start_win = api.nvim_get_current_win()
  vim.cmd "Leet"
  wait_for("the sign-in", plugin.signed_in)
  local Question = require "leetcode-ui.question"
  local function questions() return _G._Lc_state.questions end
  stub.write_problem_list { stub.problem_entry "todo", stub.problem_entry("todo", OTHER) }
  local function open_problem(question)
    local count = #questions()
    Question(stub.problem_entry("todo", question)):mount()
    wait_for("the problem", function() return #questions() == count + 1 end)
    settle()
    return questions()[#questions()], api.nvim_get_current_tabpage()
  end
  local q, tab = open_problem()
  vim.cmd.cd(vim.fn.fnameescape(elsewhere))
  ok("opening a problem does not load the debugger", package.loaded["dap"] == nil)

  local function press(lhs)
    local map = vim.fn.maparg(lhs, "n", false, true)
    assert(map.buffer == 1 and map.callback, "no key " .. lhs .. " in buffer " .. api.nvim_buf_get_name(0))
    map.callback()
  end
  --- Makes `body` the method's; `line(n)` is the number of its line `n` in the file.
  local before = 0
  local function solve(body)
    before = #assert(plugin.code_section(tab)).before
    local code = { "class Solution:", "    def twoSum(self, nums: List[int], target: int) -> List[int]:" }
    vim.list_extend(code, vim.split(vim.text.indent(8, body), "\n"))
    assert(plugin.replace_code(tab, code))
  end
  local function line(n) return before + 2 + n end
  local function debug_window(there) return vim.iter(api.nvim_tabpage_list_wins(there or tab)):find(debugger.is_window) end
  local function debug_windows_anywhere() return vim.tbl_filter(debugger.is_window, api.nvim_list_wins()) end
  --- The driver's processes.
  local function drivers()
    return vim.trim(vim.system({ "pgrep", "-f", collect.driver() }, { text = true }):wait().stdout or "")
  end
  local printed = {}
  local function output() return table.concat(printed) end

  ------------------------------------------------------------------------------------------- a breakpoint
  solve "import os\nseen = os.environ.get('LEETCODE_TEST_ENV')\nprint('env', seen, os.getcwd())\nreturn [0, 1]"
  local dap = require "dap"
  dap.listeners.after.event_output.leetcode_debug_test = function(_, body) printed[#printed + 1] = body.output end
  local function stopped()
    local session = dap.session()
    return session ~= nil and session.stopped_thread_id ~= nil and session.current_frame ~= nil
  end
  local function start()
    printed = {}
    api.nvim_set_current_win(q.winid)
    press "<Leader>LX"
  end
  local function ended() return dap.session() == nil end
  ok("(debugpy is set up)", type(dap.adapters.python) == "function")
  api.nvim_win_set_cursor(q.winid, { line(3), 0 })
  dap.set_breakpoint()
  api.nvim_win_set_cursor(q.winid, { 1, 0 })
  ok("(the panel is shown before)", panel.window(tab) ~= nil)
  start()
  wait_for("the breakpoint", stopped)
  settle(200)
  ok(
    "the session stops at a breakpoint of the solution",
    api.nvim_win_get_cursor(q.winid)[1] == line(3),
    api.nvim_win_get_cursor(q.winid)[1]
  )
  ok(
    "in the solution's window, which keeps the focus",
    api.nvim_get_current_win() == q.winid and api.nvim_win_get_buf(q.winid) == q.bufnr
  )
  ok("the debugger's window is in the problem's tab", debug_window() ~= nil and #debug_windows_anywhere() == 1)
  ok("the testcase panel has made room for it", panel.window(tab) == nil)
  local function debug_text()
    return table.concat(api.nvim_buf_get_lines(api.nvim_win_get_buf(debug_window()), 0, -1, false), "\n")
  end
  ok(
    "which lists the solution's variables",
    vim.wait(5000, function() return has(debug_text(), "target") and has(debug_text(), "seen") end, 20),
    debug_text()
  )
  ok("the solution was saved", not vim.bo[q.bufnr].modified)
  local frames
  dap.session():request("stackTrace", { threadId = dap.session().stopped_thread_id }, function(_, response)
    frames = vim.tbl_map(function(frame) return frame.name end, response.stackFrames)
  end)
  wait_for("the stack", function() return frames ~= nil end)
  ok(
    "the stack is the solution's alone: neither the driver nor LeetCode's names are in it",
    vim.deep_equal(frames, { "Solution.twoSum" }) or vim.deep_equal(frames, { "twoSum" }),
    vim.inspect(frames)
  )

  local mark = #notes
  press "<Leader>LX"
  settle()
  ok(
    "a second session is refused while one goes on",
    has(told_since(mark), "a testcase is being debugged") and #vim.tbl_keys(dap.sessions()) == 1,
    told_since(mark)
  )

  dap.continue()
  wait_for("the program's end", ended)
  settle(200)
  ok(
    "as the case ends its result is printed",
    has(output(), "LeetCode case 1: output [0,1]; expected [0,1] (the description's Example 1): same"),
    output()
  )
  ok("the working directory's .env is not read", has(output(), "env None "), output())
  ok("and the solution runs in a directory of its own", not has(output(), elsewhere), output())
  ok("the debugger's window stays, to read that", debug_window() ~= nil and panel.window(tab) == nil)
  vim.cmd.normal(vim.keycode "<Leader>du")
  if debug_window() then require("dap-view").close(true) end
  wait_for("the panel", function() return panel.window(tab) ~= nil end)
  ok("closing it brings the panel back", debug_window() == nil and api.nvim_get_current_win() == q.winid)

  ------------------------------------------------------------------- the case on screen, an exception, restart
  dap.clear_breakpoints()
  solve "if target == 6:\n    return nums[10]\nreturn [0, 1]"
  press "<Leader>Ln"
  local reason
  dap.listeners.after.event_stopped.leetcode_debug_test = function(_, body) reason = body.reason end
  start()
  wait_for("the exception", stopped)
  settle(200)
  ok(
    "an exception stops at the line of the solution that raised it",
    reason == "exception" and api.nvim_win_get_cursor(q.winid)[1] == line(2),
    vim.inspect { reason, api.nvim_win_get_cursor(q.winid) }
  )
  solve "if target == 6:\n    return [7, 7]\nreturn [0, 1]"
  dap.restart()
  wait_for("the restarted program's end", function() return ended() and has(output(), "LeetCode case") end)
  ok(
    "a restart debugs the case on screen (the second) with the code as it is then",
    has(output(), "LeetCode case 2: output [7,7]; no expected output is known"),
    output()
  )
  settle(200)
  require("dap-view").close(true)

  ------------------------------------------------------------------------------------------ F5's choices
  local offered
  local ui_select = vim.ui.select
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.select = function(items, _, on_choice)
    offered = vim.tbl_map(function(item) return item.name end, items)
    on_choice(items[vim.fn.index(offered, "LeetCode: debug case 1") + 1])
  end
  api.nvim_set_current_win(q.winid)
  printed = {}
  dap.continue()
  wait_for("the program started by F5", function() return ended() and has(output(), "LeetCode case") end)
  ok(
    "F5 in a solution offers its cases",
    vim.tbl_contains(offered, "LeetCode: debug case 1") and vim.tbl_contains(offered, "LeetCode: debug case 2"),
    vim.inspect(offered)
  )
  ok("and debugs the one chosen", has(output(), "LeetCode case 1: output [0,1]"), output())
  vim.ui.select = ui_select
  local provide = dap.providers.configs["user.leetcode"]
  ok("F5 in another file does not offer them", #provide(api.nvim_win_get_buf(start_win)) == 0)
  settle(200)
  require("dap-view").close(true)

  ---------------------------------------------------------------------------------------------- refused
  local python_adapter = dap.adapters.python
  dap.adapters.python = nil
  mark = #notes
  start()
  settle()
  ok(
    "without debugpy the user is told",
    has(told_since(mark), "debugpy") and ended() and debug_window() == nil,
    told_since(mark)
  )
  dap.adapters.python = python_adapter
  local case = panel.of(tab).case_bufs[2]
  api.nvim_buf_set_lines(case, 0, 1, false, { "[3,2" })
  mark = #notes
  start()
  settle()
  ok(
    "a case that is no JSON is not debugged",
    has(told_since(mark), "Case 2, line 1 is not a JSON value") and ended(),
    told_since(mark)
  )
  api.nvim_buf_set_lines(case, 0, 1, false, { "[3,2,4]" })
  settle()

  ------------------------------------------------------------------------------------- from another tab
  solve "import time\ntime.sleep(1)\nx = 1\nreturn [0, 1]"
  api.nvim_win_set_cursor(q.winid, { line(3), 0 })
  dap.set_breakpoint()
  start()
  wait_for("the session", function() return dap.session() ~= nil end)
  api.nvim_set_current_tabpage(api.nvim_win_get_tabpage(start_win))
  wait_for("the breakpoint", stopped)
  settle(200)
  ok(
    "a stop while you are in another tab comes back to the solution's window",
    api.nvim_get_current_win() == q.winid and #api.nvim_list_tabpages() == 3,
    #api.nvim_list_tabpages()
  )

  dap.continue()
  wait_for("the program's end", ended)

  -- the debugger's own code is the one installed, whatever the current tab's directory has
  local hostile = vim.fs.joinpath(vim.fn.stdpath "cache", "hostile")
  local ran = hostile .. "/ran"
  vim.fn.mkdir(hostile .. "/debugpy/adapter", "p")
  vim.fn.writefile({}, hostile .. "/debugpy/__init__.py")
  vim.fn.writefile(
    { "import pathlib", ("pathlib.Path(%q).touch()"):format(ran) },
    hostile .. "/debugpy/adapter/__main__.py"
  )
  start()
  wait_for("the breakpoint", stopped)
  vim.cmd("tabnew | tcd " .. vim.fn.fnameescape(hostile))
  local hostile_tab, first = api.nvim_get_current_tabpage(), dap.session()
  dap.restart()
  vim.wait(20000, function() return (dap.session() ~= first and stopped()) or vim.uv.fs_stat(ran) ~= nil end, 20)
  ok("a restart from another tab runs nothing of that tab's directory", vim.uv.fs_stat(ran) == nil)
  ok("and debugs the solution", dap.session() ~= first and stopped() and api.nvim_get_current_win() == q.winid)
  --- Ends the session, which never starts when its adapter is not debugpy's.
  local function finish()
    if stopped() then
      dap.continue()
    elseif dap.session() then
      dap.session():close()
    end
    wait_for("the program's end", ended)
  end
  finish()
  vim.fn.delete(ran)
  api.nvim_set_current_tabpage(hostile_tab)
  dap.run_last()
  vim.wait(20000, function() return stopped() or vim.uv.fs_stat(ran) ~= nil end, 20)
  ok("nor does running the last case again", vim.uv.fs_stat(ran) == nil and stopped())
  finish()
  api.nvim_set_current_tabpage(hostile_tab)
  vim.cmd "tabclose"
  api.nvim_set_current_win(q.winid)

  -- a recursion as deep as a run's
  dap.clear_breakpoints()
  solve "@cache\ndef f(n):\n    return 0 if n == 0 else 1 + f(n - 1)\nreturn [f(20000)]"
  start()
  wait_for("the program's end", function() return stopped() or (ended() and has(output(), "LeetCode case 2")) end)
  ok("a memoised recursion 20000 deep under the debugger", has(output(), "LeetCode case 2: output [20000]"), output())
  finish()
  settle(200)
  require("dap-view").close(true)

  -- the case of an older result
  solve "return [target, 0]"
  panel.of(tab):show(false)
  press "<Leader>Lx"
  wait_for("the local run", function() return panel.of(tab).local_run == nil end)
  press "<Leader>Ln"
  ok("(the second case's result is on screen)", panel.of(tab):case_on_screen() == 2)
  local bufs = panel.of(tab).case_bufs
  local lines_of = vim.tbl_map(function(buf) return api.nvim_buf_get_lines(buf, 0, -1, false) end, { bufs[1], bufs[2] })
  api.nvim_buf_set_lines(bufs[1], 0, -1, false, lines_of[2])
  api.nvim_buf_set_lines(bufs[2], 0, -1, false, lines_of[1])
  start()
  wait_for("the program's end", function() return ended() and has(output(), "LeetCode case") end)
  ok(
    "the case whose result is on screen is debugged, wherever it is now",
    has(output(), "LeetCode case 1: output [6,0]"),
    output()
  )
  settle(200)
  require("dap-view").close(true)
  wait_for("the panel", function() return panel.window(tab) ~= nil end)
  api.nvim_buf_set_lines(bufs[1], 0, -1, false, { "[1]", "1" })
  mark = #notes
  start()
  settle()
  ok(
    "and none when it is gone",
    ended() and has(told_since(mark), "not among the testcases any more"),
    told_since(mark)
  )
  api.nvim_buf_set_lines(bufs[1], 0, -1, false, lines_of[1])
  api.nvim_buf_set_lines(bufs[2], 0, -1, false, lines_of[2])
  settle()

  -- LeetCode's text in the debugger's window
  solve "print('from the case \\u202e', '\\x1b[31m')\nreturn [0, 1]"
  local on_screen = api.nvim_buf_get_lines(panel.of(tab).case_bufs[2], 0, -1, false)
  local expected = require "user.leetcode.localrun.expected"
  expected.remember("two-sum", on_screen, "[0,\226\128\174\27[31m1]", "run")
  start()
  wait_for("the program's end", function() return ended() and has(output(), "LeetCode case 2") end)
  settle(200)
  local repl = vim.iter(api.nvim_list_bufs()):find(function(buf) return vim.bo[buf].filetype == "dap-repl" end)
  local written = table.concat(api.nvim_buf_get_lines(repl, 0, -1, false), "\n")
  ok(
    "invisible characters are spelled out in the REPL",
    has(written, "expected [0,<U+202E>") and has(written, "from the case <U+202E>"),
    written
  )
  ok("none is there as it is", not has(written, "\226\128\174"), written)
  ok("a control character is only text of the buffer", has(written, "\27[31m"), vim.inspect(written))
  expected.reset()
  require("dap-view").close(true)
  api.nvim_win_set_cursor(q.winid, { line(1), 0 })
  dap.set_breakpoint()
  start()
  wait_for("the breakpoint", stopped)
  settle(200)

  --------------------------------------------------------------------------------------- closing the problem
  --- `close` closes the problem while it is stopped at a breakpoint: what is left of it.
  local function gone(name, close)
    local count = #questions()
    vim.cmd "messages clear"
    vim.v.errmsg = ""
    close()
    wait_for(name .. ": the problem to close", function() return #questions() == count - 1 end)
    ok(
      name .. ": the session ends, and its program",
      vim.wait(8000, function() return ended() and drivers() == "" end, 50),
      vim.inspect { ended(), drivers() }
    )
    settle(300)
    ok(name .. ": the debugger's window goes", #debug_windows_anywhere() == 0)
    ok(name .. ": so does the problem's tab", not api.nvim_tabpage_is_valid(tab))
    ok(
      name .. ": without an error",
      vim.v.errmsg == "" and not has(stub.messages(), "E855") and not has(stub.messages(), "Error"),
      vim.v.errmsg .. "\n" .. stub.messages()
    )
  end
  local function debugging(question)
    q, tab = open_problem(question)
    solve "x = 1\nreturn [0, 1]"
    api.nvim_win_set_cursor(q.winid, { line(1), 0 })
    dap.clear_breakpoints()
    dap.set_breakpoint()
    start()
    wait_for("the breakpoint", stopped)
    settle(200)
  end
  gone("<Leader>x", function() press "<Leader>x" end)
  debugging()
  gone(":q in the solution", function() vim.cmd "q" end)
  debugging()
  vim.cmd "Leet desc"
  settle()
  gone(":q, with the description hidden", function() vim.cmd "q" end)
  debugging()
  vim.cmd "Leet desc"
  settle()
  -- (a save that writes nothing leaves the solution modified, as Cancel does: a headless Neovim answers Yes)
  api.nvim_buf_set_lines(q.bufnr, -1, -1, false, { "# edited" })
  local writes_nothing = api.nvim_create_autocmd("BufWriteCmd", { buffer = q.bufnr, callback = function() end })
  press "<Leader>x"
  settle(300)
  ok(
    "<Leader>x whose question is cancelled leaves the session as it is",
    api.nvim_tabpage_is_valid(tab) and stopped() and debug_window() ~= nil
  )
  api.nvim_del_autocmd(writes_nothing)
  gone("<Leader>x, with the description hidden", function() press "<Leader>x" end)
  debugging()
  gone(":tabclose", function() vim.cmd "tabclose" end)
  debugging()
  gone("closing it from another tab", function()
    local buf = q.bufnr
    api.nvim_set_current_tabpage(api.nvim_win_get_tabpage(start_win))
    require("user.leetcode.solutions").close(buf)
  end)

  -- (a session of another problem is not the closed one's)
  local other = open_problem(OTHER)
  debugging()
  local count = #questions()
  require("user.leetcode.solutions").close(other.bufnr)
  wait_for("the other problem to close", function() return #questions() == count - 1 end)
  settle(200)
  ok("closing another problem leaves the session alone", dap.session() ~= nil and debug_window() ~= nil)

  dap.continue()
  wait_for("the program's end", ended)
  settle(200)
  gone(":q after the program has ended, its window still open", function()
    api.nvim_set_current_win(q.winid)
    vim.cmd "q"
  end)

  debugging()
  local requests = vim.fs.dirname(dap.session().config.args[1])
  ok("the requests are in a directory only you can enter", vim.uv.fs_stat(requests).mode % 512 == tonumber("700", 8))
  -- (then only the debugger's window stands beside the solution's: E855 if it had to go as that one closes)
  vim.cmd "Leet desc"
  settle()
  vim.v.errmsg = ""
  vim.cmd "messages clear"
  vim.cmd "Leet exit"
  wait_for("LeetCode to close", function() return plugin.menu_buffer() == nil and #questions() == 0 end)
  ok(
    ":Leet exit ends the session and its program",
    vim.wait(8000, function() return ended() and drivers() == "" end, 50)
  )
  settle(300)
  ok(
    "and leaves neither a window of the debugger nor a tab",
    #debug_windows_anywhere() == 0 and #api.nvim_list_tabpages() == 1
  )
  ok("nor the requests", vim.uv.fs_stat(requests) == nil)
  ok("nor an autocommand", vim.fn.exists "#user_leetcode_debug" == 0)
  ok(
    "without an error",
    vim.v.errmsg == "" and not has(stub.messages(), "Error"),
    vim.v.errmsg .. "\n" .. stub.messages()
  )
  ok("F5 offers no testcase any more", #provide(0) == 0)

  local texts = vim.tbl_map(function(note) return note.msg end, notes)
  texts[#texts + 1] = stub.messages()
  ok("no notification or message holds a secret", not leaked(texts), leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

harness.finish(run, err)
