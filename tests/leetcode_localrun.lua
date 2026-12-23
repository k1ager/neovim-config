-- <Leader>Lx inside the whole configuration (lua/user/leetcode/localrun/init.lua and collect.lua, and what the
-- testcase panel does for them): a run with the real python3, what it shows in the Test Result tab, where the
-- expected outputs come from, going to an error's line, what is refused, everything that ends a run early, and what
-- is left behind.
--   tests/run.sh leetcode_localrun
-- prints "ok: N checks", or what failed and exits with 1. Run it after changing those files, and before you keep an
-- update of leetcode.nvim in lazy-lock.json. Nothing here reaches the network: LeetCode is the stand-in of
-- tests/leetcode_stub.lua.
-- Left to check by hand, signed in: a local run beside the website's for a problem with a list, one with a tree and a
-- class; the examples of a description as LeetCode sends it today.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
stub.refuse_outside_run_sh "leetcode_localrun"
local has, secret, leaked = stub.has, stub.secret, stub.leaked
local api = vim.api

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end
local function settle() vim.wait(30) end
local function told_since(mark)
  return table.concat(vim.tbl_map(function(note) return note.msg end, vim.list_slice(notes, mark + 1)), "\n")
end

local lc = stub.install()
lc.says.question = "by_slug"
local OTHER = stub.question_like { id = "2", frontend_id = "2", title = "Other", title_slug = "other" }
lc.questions["other"] = OTHER

local run, err = xpcall(function()
  local plugin = require "user.leetcode.plugin"
  local panel = require "user.leetcode.panel"
  local request = require "user.leetcode.localrun.request"

  vim.o.lines, vim.o.columns = 50, 160
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile({ ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf", secret "sess") }, cookie_file)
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

  local function press(lhs)
    local map = vim.fn.maparg(lhs, "n", false, true)
    assert(map.buffer == 1 and map.callback, "no key " .. lhs .. " in buffer " .. api.nvim_buf_get_name(0))
    map.callback()
    settle()
  end
  local function panel_buf() return api.nvim_win_get_buf((assert(panel.window(tab), "the panel is not shown"))) end
  local function panel_lines() return api.nvim_buf_get_lines(panel_buf(), 0, -1, false) end
  local function shown() return table.concat(panel_lines(), "\n") end
  local function winbar() return vim.wo[panel.window(tab)].winbar end
  --- Makes `body` the method's; it starts at `first_body_line` of the solution's file.
  local first_body_line
  local function solve(body)
    local section = assert(plugin.code_section(tab))
    local code = { "class Solution:", "    def twoSum(self, nums: List[int], target: int) -> List[int]:" }
    vim.list_extend(code, vim.split(vim.text.indent(8, body), "\n"))
    assert(plugin.replace_code(tab, code))
    first_body_line = #section.before + 3
  end
  local function going() return panel.of(tab).local_run ~= nil end
  --- <Leader>Lx from the solution, and the wait for the run's end.
  local function run_here(ms)
    api.nvim_set_current_win(q.winid)
    press "<Leader>Lx"
    wait_for("the local run", function() return not going() end, ms)
  end
  --- The processes that `sleep` for `seconds`.
  local function sleepers(seconds)
    return vim.trim(vim.system({ "pgrep", "-f", "^sleep " .. seconds }, { text = true }):wait().stdout or "")
  end
  --- What local runs left in Neovim's temporary directory.
  local function leftovers()
    local found = {}
    for name, kind in vim.fs.dir(vim.fs.dirname(vim.fn.tempname())) do
      if kind == "directory" then found[#found + 1] = name end
    end
    return found
  end
  local leftovers_before = #leftovers()
  local function nothing_left(case)
    ok(
      case .. ": no directory is left",
      vim.wait(2000, function() return #leftovers() == leftovers_before end, 10),
      vim.inspect(leftovers())
    )
  end

  -------------------------------------------------------------------------------------------------- a run
  solve 'print("target is", target)\nreturn [0, 1]'
  local asked = #lc.requests
  run_here()
  ok("<Leader>Lx shows the Test Result tab", has(winbar(), "%#LeetPanelTabSel# Test Result "), winbar())
  ok("which is headed as no verdict", panel_lines()[1] == "Local run: not LeetCode's verdict", shown())
  ok("and leaves the focus in the solution", api.nvim_get_current_win() == q.winid)
  ok(
    "the first case, compared with the description's example",
    has(shown(), "Case 1: same as expected")
      and has(shown(), "Printed\n  target is 9\nOutput\n  [0,1]\nExpected (the description's Example 1)\n  [0,1]"),
    shown()
  )
  ok("nothing was asked of LeetCode", #lc.requests == asked, #lc.requests - asked)
  ok(
    "the solution was saved",
    not vim.bo[q.bufnr].modified
      and has(table.concat(vim.fn.readfile(api.nvim_buf_get_name(q.bufnr)), "\n"), 'print("target is", target)')
  )
  ok(
    "a passed case is marked, and one that was not compared is not",
    has(winbar(), "LeetPanelCaseOkSel# \226\156\147 Case 1 ") and has(winbar(), "%#LeetPanelCase# Case 2 "),
    winbar()
  )
  press "<Leader>Ln"
  ok(
    "the second case has nothing to compare with",
    has(shown(), "Case 2: ran, with no expected output") and has(shown(), "<Leader>Lr"),
    shown()
  )
  ok(
    "the last line names the keys of a local run",
    panel_lines()[#panel_lines()] == "<Leader>L +  n/N case   x run again   X debug   j error's line   t tab   c hide",
    panel_lines()[#panel_lines()]
  )
  nothing_left "a run"

  local content = q.q.content
  q.q.content = nil
  local described, why = pcall(plugin.description_html, panel.of(tab).problem)
  ok(
    "a problem that no longer keeps its description raises, naming the tests to run",
    not described and has(why, "leetcode.nvim changed: ") and has(why, plugin.UPDATE_TESTS),
    why
  )
  q.q.content = vim.NIL
  ok("a problem LeetCode sent no description of", plugin.description_html(panel.of(tab).problem) == nil)
  q.q.content = content

  -------------------------------------------------------------------------------- what LeetCode expects
  local function judged(answer)
    lc.says.interpret = { status = 200, body = vim.json.encode { interpret_id = "runcode_1.23", test_case = "" } }
    lc.says.submit = { status = 200, body = vim.json.encode { submission_id = 1234 } }
    lc.says.check =
      { status = 200, body = vim.json.encode(vim.tbl_extend("force", { state = "SUCCESS", lang = "python3" }, answer)) }
  end
  local function leet(command)
    api.nvim_set_current_win(q.winid)
    vim.cmd("Leet " .. command)
    wait_for("the verdict", function() return not require("leetcode.runner").running and not panel.of(tab).pending end)
    settle()
  end
  judged {
    status_code = 10,
    code_answer = { "[0,1]", "[0,1]" },
    expected_code_answer = { "[0,1]", "[1,2]" },
    compare_result = "10",
  }
  leet "run"
  run_here()
  ok(
    "after a run at LeetCode, its expected outputs are compared with",
    has(shown(), "Case 2: differs") and has(shown(), "Expected (LeetCode's run)\n  [1,2]"),
    shown()
  )
  ok(
    "a case that differs is on screen first, and marked",
    has(winbar(), "LeetPanelCaseErrSel# \226\156\151 Case 2 "),
    winbar()
  )
  judged {
    status_code = 11,
    run_success = true,
    status_msg = "Wrong Answer",
    status_runtime = "N/A",
    total_correct = 1,
    total_testcases = 9,
    last_testcase = "[3,3]\n6",
    input = "[3,3]\n6",
    input_formatted = "[3,3], 6",
    code_output = "[]",
    expected_output = "[0,1]",
    std_output = "",
    submission_id = "1234",
  }
  leet "submit"
  press "<Leader>Lu"
  run_here()
  press "<Leader>LN"
  press "<Leader>Ln"
  press "<Leader>Ln"
  ok(
    "the input a submission failed at has LeetCode's output",
    has(shown(), "Expected (LeetCode's submission)"),
    shown()
  )
  require("user.leetcode.localrun.expected").reset()

  ------------------------------------------------------------------------------------------- an error
  solve "if target == 6:\n    return nums[10]\nreturn [0, 1]"
  run_here()
  local at = first_body_line + 1
  ok(
    "an error is on screen, with its line",
    has(shown(), "IndexError: list index out of range")
      and has(shown(), ("line %d  twoSum: return nums[10]"):format(at)),
    shown()
  )
  api.nvim_win_set_cursor(q.winid, { 1, 0 })
  press "<Leader>Lj"
  ok(
    "<Leader>Lj goes to it",
    api.nvim_win_get_cursor(q.winid)[1] == at and api.nvim_get_current_line():find "nums%[10%]" ~= nil,
    api.nvim_get_current_line()
  )
  vim.cmd 'execute "normal! \\<C-o>"'
  ok("and <C-o> back", api.nvim_win_get_cursor(q.winid)[1] == 1)

  solve "return self.other(nums)\ndef other(self, nums):\n    return nums[10]"
  -- (`def` at the method's own depth)
  local lines = api.nvim_buf_get_lines(q.bufnr, 0, -1, false)
  for i, line in ipairs(lines) do
    if line:find "def other" or line:find "nums%[10%]" then
      api.nvim_buf_set_lines(q.bufnr, i - 1, i, false, { line:sub(5) })
    end
  end
  run_here()
  local rows = {}
  for i, line in ipairs(panel_lines()) do
    if line:find "^  line %d+  " then rows[#rows + 1] = i end
  end
  ok("every call of the solution's is named", #rows == 2, shown())
  api.nvim_set_current_win(panel.window(tab))
  api.nvim_win_set_cursor(0, { rows[1], 0 })
  press "<Leader>Lj"
  ok(
    "from a call's line in the panel, <Leader>Lj goes to that call",
    api.nvim_get_current_win() == q.winid and has(api.nvim_get_current_line(), "return self.other"),
    api.nvim_get_current_line()
  )

  solve "return ("
  run_here()
  ok(
    "a syntax error: nothing was run",
    panel_lines()[2] == "Nothing was run:" and has(shown(), "syntax error"),
    shown()
  )
  solve "return [0, 1]"
  run_here()
  local mark = #notes
  press "<Leader>Lj"
  ok("a result without an error has no line to go to", has(told_since(mark), "names no line"), told_since(mark))

  ------------------------------------------------------------------------------------------ ending early
  local HANGS = "import subprocess\nsubprocess.Popen(['sleep', '%s'])\nwhile True:\n    pass"
  solve(HANGS:format "98701")
  api.nvim_set_current_win(q.winid)
  press "<Leader>Lx"
  ok(
    "a run that goes on says so, and names the key that stops it",
    has(shown(), "Running 3 cases... <Leader>Lx stops it."),
    shown()
  )
  wait_for("the solution's own process", function() return sleepers "98701" ~= "" end)
  local request_file = vim.fn.glob(vim.fs.dirname(vim.fn.tempname()) .. "/*/request.json")
  ok(
    "its directory is one only you can enter",
    vim.uv.fs_stat(vim.fs.dirname(request_file)).mode % 512 == tonumber("700", 8),
    request_file
  )
  mark = #notes
  asked = #lc.requests
  vim.cmd "Leet run"
  ok(
    "a run at LeetCode waits for it",
    has(told_since(mark), "a local run is still going: <Leader>Lx stops it.") and #lc.requests == asked,
    told_since(mark)
  )
  press "<Leader>Lx"
  wait_for("the run to stop", function() return not going() end, 1000)
  ok("<Leader>Lx again stops it", has(shown(), "Stopped by you.") and has(shown(), "Case 1: did not finish"), shown())
  ok(
    "with what the solution had started",
    vim.wait(2000, function() return sleepers "98701" == "" end, 20),
    sleepers "98701"
  )
  nothing_left "a run stopped by hand"

  local LEAVES = "import subprocess\nsubprocess.Popen(['sleep', '%s'], start_new_session=%s)\n%s"
  solve(LEAVES:format("98707", "True", "while True:\n    pass"))
  api.nvim_set_current_win(q.winid)
  press "<Leader>Lx"
  wait_for("the solution's own process", function() return sleepers "98707" ~= "" end)
  press "<Leader>Lx"
  ok(
    "a process that left the run's group does not keep a stopped run open",
    vim.wait(2000, function() return not going() end, 10)
  )
  vim.system({ "pkill", "-f", "^sleep 98707" }):wait()
  wait_for("the run to end", function() return not going() end)
  solve(LEAVES:format("98708", "False", "return [0, 1]"))
  local began = vim.uv.hrtime()
  run_here(20000)
  local took = (vim.uv.hrtime() - began) / 1e9
  ok("nor does one in the group keep a finished run open", took < 5 and sleepers "98708" == "", took)
  ok("whose results are whole", has(shown(), "3 cases: ") and not has(shown(), "The run"), shown())

  request.LIMITS.case_seconds = 0.5
  solve(HANGS:format "98702")
  run_here(20000)
  ok(
    "a case that goes on for too long is stopped, and the next one runs",
    has(shown(), "Case 1: stopped") and has(shown(), "no answer within 0.5 seconds"),
    shown()
  )
  ok(
    "what it had started goes with the run",
    vim.wait(2000, function() return sleepers "98702" == "" end, 20),
    sleepers "98702"
  )
  nothing_left "a run over the time limit"

  solve "while True:\n    try:\n        while True:\n            pass\n    except BaseException:\n        pass"
  local started = vim.uv.hrtime()
  run_here(30000)
  local seconds = (vim.uv.hrtime() - started) / 1e9
  ok(
    "a case that will not be stopped ends the run",
    has(shown(), "the run took too long as a whole") and seconds < 15,
    shown() .. seconds
  )

  solve "import os\nwhile True:\n    os.write(1, b'x' * 65536)"
  run_here(20000)
  ok("so does one that prints without end past the capture", has(shown(), "too much was printed"), shown())
  solve "import os, signal\nos.kill(os.getpid(), signal.SIGSEGV)"
  run_here()
  ok("a crash names its signal", has(shown(), "The run was ended by signal 11."), shown())
  nothing_left "a crash"

  -- a solution can do as it likes in the run's directory
  local FORGES = "import os\nwith open('results.jsonl', 'a') as results:\n    results.write('%s\\n')\nos._exit(0)"
  solve(FORGES:format '{"event":"case","index":NaN,"status":"ok"}')
  api.nvim_set_current_win(q.winid)
  press "<Leader>Lx"
  vim.wait(5000, function() return not has(shown(), "Running") end, 10)
  ok("a record for no case leaves the panel right", has(shown(), "The run ended early"), shown())
  solve(
    FORGES:format '{"event":"case","index":1,"status":"error","error":{"message":"m","frames":[[900,"g","s"],[0,"f","s"]],"skipped":0}}'
  )
  run_here()
  ok("<Leader>Lj, with a line 0 and one past the end", (pcall(press, "<Leader>Lj")))
  ok(
    "goes to the solution's last line",
    api.nvim_win_get_cursor(q.winid)[1] == api.nvim_buf_line_count(q.bufnr),
    api.nvim_win_get_cursor(q.winid)[1]
  )
  solve "import os\nos.remove('results.jsonl')\nos.mkfifo('results.jsonl')\nreturn [0, 1]"
  run_here()
  ok("a pipe in place of the results does not hold Neovim up", has(shown(), "Case 1: same as expected"), shown())
  nothing_left "a run that replaced its files"
  request.LIMITS.case_seconds = 5

  --- The callback that ends a run as Neovim quits.
  local function on_quit()
    return vim
      .iter(api.nvim_get_autocmds { event = "VimLeavePre" })
      :find(function(autocmd) return has(autocmd.desc, "End the local run") end)
  end
  ok("without a run nothing waits for Neovim to quit", on_quit() == nil)
  solve(HANGS:format "98703")
  press "<Leader>Lx"
  wait_for("the solution's own process", function() return sleepers "98703" ~= "" end)
  assert(on_quit(), "no VimLeavePre autocommand").callback {}
  ok("the run's directory goes as Neovim quits", #leftovers() == leftovers_before, vim.inspect(leftovers()))
  -- (Neovim runs no callback any more as it quits: this waits without running its event loop)
  local alive = assert(io.popen "sleep 0.3; pgrep -f '^sleep 98703'"):read "*a"
  ok("a run ends as Neovim quits, with what it had started", alive == "", alive)
  wait_for("the run to end", function() return not going() end)

  ---------------------------------------------------------------------------------------------- refused
  local function refused(name, words)
    api.nvim_set_current_win(q.winid)
    local before = #notes
    press "<Leader>Lx"
    ok(name .. ": refused, in words of ours", has(told_since(before), words) and not going(), told_since(before))
  end
  solve "return [0, 1]"
  press "<Leader>Lt"
  local case = panel.of(tab).case_bufs[1]
  api.nvim_buf_set_lines(case, 0, 1, false, { "[2,7" })
  refused("a case that is no JSON", "Case 1, line 1 is not a JSON value")
  ok("which is then on screen", panel_buf() == case)
  api.nvim_buf_set_lines(case, 0, 1, false, { "[2,7,11,15]" })
  settle()
  local whole = api.nvim_buf_get_lines(q.bufnr, 0, -1, false)
  api.nvim_buf_set_lines(q.bufnr, 0, -1, false, { "class Solution: pass" })
  refused("a solution without its markers", plugin.NO_CODE_SECTION)
  api.nvim_buf_set_lines(q.bufnr, 0, -1, false, whole)
  lc.says.check = { status = 200, body = vim.json.encode { state = "STARTED" } }
  vim.cmd "Leet run"
  wait_for("the run to be sent", function() return panel.of(tab).pending ~= nil end)
  refused("while LeetCode judges", "still waiting for LeetCode's verdict")
  judged { status_code = 10, code_answer = {}, expected_code_answer = {}, compare_result = "1" }
  wait_for("the verdict", function() return not panel.of(tab).pending end, 10000)
  local meta = panel.of(tab).problem.meta
  meta.manual = true
  refused("a problem with a driver of LeetCode's own", request.MANUAL)
  meta.manual = nil
  local exepath = vim.fn.exepath
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.fn.exepath = function() return "" end
  refused("without a python3", "no python3 on $PATH")
  vim.fn.exepath = exepath
  local python3_buf = q.bufnr
  q:change_lang "cpp"
  wait_for("C++", function() return q.lang == "cpp" and q.bufnr ~= python3_buf end)
  settle()
  refused("another language", "local runs are for Python 3")
  q:change_lang "python3"
  wait_for("Python 3 again", function() return q.lang == "python3" end)
  settle()

  ------------------------------------------------------------------------------- other tabs, and closing
  solve "import time\ntime.sleep(0.3)\nreturn [0, 1]"
  api.nvim_set_current_win(q.winid)
  press "<Leader>Lx"
  mark = #notes
  local q2, tab2 = open_problem(OTHER)
  wait_for("the run in the other tab", function() return not going() end)
  ok(
    "a run that ends in another tab is told in a line",
    has(told_since(mark), "Local run of 1.two-sum.py: 3 cases: "),
    told_since(mark)
  )
  ok("and leaves you where you are", api.nvim_get_current_tabpage() == tab2)

  tab, q = tab2, q2
  local function gone(name, close, seconds_asleep)
    solve(HANGS:format(seconds_asleep))
    api.nvim_set_current_win(q.winid)
    press "<Leader>Lx"
    wait_for("the solution's own process", function() return sleepers(seconds_asleep) ~= "" end)
    local count = #questions()
    vim.v.errmsg = ""
    close()
    wait_for(name .. ": the problem to close", function() return #questions() == count - 1 end)
    ok(name .. " ends the run", vim.wait(2000, function() return sleepers(seconds_asleep) == "" end, 20))
    nothing_left(name)
    ok(
      name .. ": without an error",
      vim.v.errmsg == "" and not has(stub.messages(), "Error"),
      vim.v.errmsg .. stub.messages()
    )
  end
  vim.cmd "messages clear"
  gone("<Leader>x", function() press "<Leader>x" end, "98704")
  q, tab = open_problem(OTHER)
  vim.cmd "messages clear"
  gone(":q", function() vim.cmd "q" end, "98705")
  q, tab = open_problem(OTHER)
  solve(HANGS:format "98706")
  press "<Leader>Lx"
  wait_for("the solution's own process", function() return sleepers "98706" ~= "" end)
  vim.v.errmsg = ""
  vim.cmd "Leet exit"
  wait_for("LeetCode to close", function() return plugin.menu_buffer() == nil and #questions() == 0 end)
  ok(":Leet exit ends the run", vim.wait(2000, function() return sleepers "98706" == "" end, 20))
  nothing_left ":Leet exit"
  ok(":Leet exit: without an error", vim.v.errmsg == "", vim.v.errmsg)
  ok(
    "the driver left no bytecode in the configuration",
    #vim.fn.glob(vim.fn.stdpath "config" .. "/**/__pycache__", true, true) == 0
  )

  local texts = vim.tbl_map(function(note) return note.msg end, notes)
  texts[#texts + 1] = stub.messages()
  ok("no notification or message holds a secret", not leaked(texts), leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

harness.finish(run, err)
