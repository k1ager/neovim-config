-- The LeetCode testcase panel inside the whole configuration (lua/user/leetcode/panel/, and the console it is to
-- leetcode.nvim in lua/user/leetcode/plugin.lua): that the plugin uses a problem's console only as the panel
-- knows, the panel's window and keys, the exact text a run sends, what is refused before anything is sent, the
-- states and failures of a run, verdicts of runs and submissions, the cases' labels under editing, the raw form
-- of the cases, and what closing leaves.
--   tests/run.sh leetcode_panel
-- prints "ok: N checks", or what failed and exits with 1. Run it after changing those files, and before you keep
-- an update of leetcode.nvim in lazy-lock.json.
-- Nothing here reaches the network: LeetCode is the stand-in of tests/leetcode_stub.lua, whose answers to runs
-- are built from leetcode.nvim's description of them, not recorded from LeetCode.
-- Left to check by hand, signed in: a run and a submission against LeetCode (the input, output and expected text
-- beside the website's; a wrong answer's marks; a compile error; a runtime error in the second of three cases;
-- `while True: pass`); a class problem and one with strings and null; the panel's look, its height on a small
-- screen, and that typing in a case opens no completion menu.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
-- (this test writes leetcode.nvim's cookie file and solution files in Neovim's cache and data directories)
stub.refuse_outside_run_sh "leetcode_panel"
local has, secret, leaked = stub.has, stub.secret, stub.leaked
local api = vim.api

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end
local function settle() vim.wait(30) end
--- What the user was told since `mark` notifications, as one text.
local function told_since(mark)
  return table.concat(vim.tbl_map(function(note) return note.msg end, vim.list_slice(notes, mark + 1)), "\n")
end

local lc = stub.install()
lc.says.question = "question"

local run, err = xpcall(function()
  local plugin = require "user.leetcode.plugin"
  local panel = require "user.leetcode.panel"
  local errors = require "user.leetcode.errors"

  ------------------------------------------------------------------------------------------------ census
  -- Every line of the plugin that names a console, outside the console's own modules: the uses of a problem's
  -- console that plugin.lua's console answers, and the lines that are no use of one. A line that is not here is
  -- a use this configuration does not know. Not caught: a console reached under another name (`local c =
  -- q.console`), a use at another time (the console shown before the question_enter hook), a method that keeps
  -- its name and changes its meaning.
  local USES = {
    ["leetcode/runner/init.lua"] = {
      "data_input = not submit and question.console.testcase:content(),",
      "question.console.result:handle(item)",
    },
    ["leetcode/api/interpreter.lua"] = { "q.console.testcase:snapshot(id, res)", "q.console.result:clear()" },
    ["leetcode/command/init.lua"] = {
      "function cmd.console()", -- the command's name
      "q.console:toggle()",
      "q.console:run()",
      "q.console:run(true)",
      "console = { cmd.console },", -- the command's name
    },
    ["leetcode/config/template.lua"] = { "console = {" }, -- the options of the plugin's own console
    ["leetcode-ui/question.lua"] = {
      'local Console = require("leetcode-ui.layout.console")',
      "---@field console lc.ui.Console",
      "self.console:unmount()",
      "self.console = Console(self)", -- the console the panel replaces
    },
    -- the plugin's own drawing of results, reached only from its console's result popup
    ["leetcode-ui/group/cases.lua"] = {
      "---@field console lc.ui.Console",
      'self.console.result:map("n", i, function()',
      "self.console.result:draw()",
      "self.console = parent",
    },
  }
  local plugin_lua = vim.fn.stdpath "data" .. "/lazy/leetcode.nvim/lua"
  local found = {}
  for path, kind in vim.fs.dir(plugin_lua, { depth = 10 }) do
    local own = path == "leetcode-ui/layout/console.lua" or vim.startswith(path, "leetcode-ui/popup/console/")
    if kind == "file" and path:match "%.lua$" and not own then
      for _, line in ipairs(vim.fn.readfile(plugin_lua .. "/" .. path)) do
        if line:find("console", 1, true) then
          found[path] = found[path] or {}
          table.insert(found[path], vim.trim(line))
        end
      end
    end
  end
  for _, lines in pairs(found) do
    table.sort(lines)
  end
  for _, lines in pairs(USES) do
    table.sort(lines)
  end
  ok(
    "leetcode.nvim changed: it uses a problem's console in another way than lua/user/leetcode/plugin.lua knows (run tests/run.sh "
      .. plugin.UPDATE_TESTS
      .. ")",
    vim.deep_equal(found, USES),
    vim.inspect(found)
  )

  ---------------------------------------------------------------------------------------------- signed in
  vim.o.lines, vim.o.columns = 50, 160
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile(
    { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-panel", secret "sess-panel") },
    cookie_file
  )
  vim.cmd "Leet"
  wait_for("the sign-in", plugin.signed_in)
  local Question = require "leetcode-ui.question"
  local Runner = require "leetcode.runner"
  local function questions() return _G._Lc_state.questions end
  local menu_win = _G._Lc_state.menu.winid
  stub.write_problem_list { stub.problem_entry "todo" }

  local requests_before_open = #lc.requests
  local bufs_before = api.nvim_list_bufs()
  local function open_problem(entry)
    local count = #questions()
    Question(entry or stub.problem_entry "todo"):mount()
    wait_for("the problem", function() return #questions() == count + 1 end)
    settle()
    return questions()[#questions()]
  end
  local q = open_problem()
  local tab = api.nvim_get_current_tabpage()
  local function panel_win() return panel.window(tab) end
  local function panel_buf() return api.nvim_win_get_buf((assert(panel_win(), "the panel is not shown"))) end
  local function panel_lines() return api.nvim_buf_get_lines(panel_buf(), 0, -1, false) end
  local function winbar() return vim.wo[panel_win()].winbar end
  --- The winbar's text, without its highlight items.
  local function bar_text() return (winbar():gsub("%%#[%w_]+#", ""):gsub("%%%*", "")) end
  --- Presses the LeetCode key `lhs` in the current buffer.
  local function press(lhs)
    local map = vim.fn.maparg(lhs, "n", false, true)
    assert(map.buffer == 1 and map.callback, "no key " .. lhs .. " in buffer " .. api.nvim_buf_get_name(0))
    map.callback()
    settle()
  end
  local ui_select = vim.ui.select
  local asked = {}
  --- Runs `fn` with every question answered `answer`.
  local function answering(answer, fn)
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.ui.select = function(items, opts, on_choice)
      asked[#asked + 1] = { items = items, prompt = opts.prompt }
      on_choice(answer)
    end
    fn()
    vim.ui.select = ui_select
  end

  ------------------------------------------------------------------------------------------ installation
  ok("(the screen is tall enough for the panel to show by itself)", api.nvim_win_get_height(q.winid) >= 24)
  local unknown, why = pcall(function() return q.console.bufnr end)
  ok(
    "the problem's console is the panel's: a use it does not know raises, naming the tests to run",
    not unknown and has(why, "leetcode.nvim changed: it uses question.console.bufnr") and has(why, plugin.UPDATE_TESTS),
    why
  )
  local made = vim.tbl_filter(function(buf) return not vim.tbl_contains(bufs_before, buf) end, api.nvim_list_bufs())
  local of_panel = vim.tbl_filter(function(buf) return vim.bo[buf].filetype == panel.FILETYPE end, made)
  -- (the plugin's own buffers of a problem: its description, and its info popup's text and border)
  local expected = vim.list_extend({ q.bufnr, q.description.bufnr, q.info.bufnr, q.info.border.bufnr }, of_panel)
  local strays = vim.tbl_filter(function(buf) return not vim.tbl_contains(expected, buf) end, made)
  ok(
    "the plugin's console left no buffer behind",
    #strays == 0,
    vim.inspect(
      vim.tbl_map(
        function(buf) return { buf, vim.bo[buf].filetype, api.nvim_buf_get_lines(buf, 0, 2, false) } end,
        strays
      )
    )
  )
  ok("the panel has a buffer per example and one for results", #of_panel == 3, #of_panel)

  ---------------------------------------------------------------------------------------------- showing
  ok("the panel shows by itself as the problem opens", panel_win() ~= nil)
  ok("without taking the focus", api.nvim_get_current_win() == q.winid)
  local position = vim.fn.win_screenpos(panel_win())
  local solution_position = vim.fn.win_screenpos(q.winid)
  ok(
    "under the solution, in its column",
    position[2] == solution_position[2]
      and position[1] > solution_position[1]
      and api.nvim_win_get_width(panel_win()) == api.nvim_win_get_width(q.winid),
    vim.inspect { position, solution_position }
  )
  ok(
    "the Testcase tab, on the first of two cases",
    bar_text() == " Testcase  Test Result     Case 1   Case 2 " and has(winbar(), "%#LeetPanelCaseSel# Case 1 "),
    winbar()
  )
  ok("which is the first example", vim.deep_equal(panel_lines(), { "[2,7,11,15]", "9" }), vim.inspect(panel_lines()))
  local buffers = require "user.leetcode.buffers"
  ok("a case is a LeetCode pane", buffers.kind(panel_buf()) == "pane")
  local function own_keys(buf)
    return vim.tbl_filter(
      function(map) return not vim.startswith(map.lhs, vim.g.mapleader) end,
      api.nvim_buf_get_keymap(buf, "n")
    )
  end
  api.nvim_set_current_win(panel_win())
  settle()
  ok(
    "a case maps no key but the <Leader> keys: q, <Tab> and the rest are Vim's",
    #own_keys(panel_buf()) == 0,
    vim.inspect(own_keys(panel_buf()))
  )
  ok("the panel's window keeps its buffer", vim.wo[panel_win()].winfixbuf and not pcall(vim.cmd.enew))
  ok(
    "a case is no file: it cannot be written, is not listed and has no swap file",
    vim.bo.buftype == "nowrite" and not vim.bo.buflisted and not vim.bo.swapfile and not vim.bo.modeline
  )
  ok("completion is off in it", vim.b.completion == false)

  --- The labels and notes drawn in `buf`: per line (from 1) what stands before its text and after it; `below`
  --- holds the lines drawn under the last.
  local function drawn(buf)
    local ns = api.nvim_get_namespaces().user_leetcode_panel
    local shown = { before = {}, after = {}, below = {} }
    for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
      local row, details = mark[2] + 1, mark[4]
      local text = table.concat(vim.tbl_map(function(chunk) return chunk[1] end, details.virt_text or {}))
      if details.virt_text_pos == "inline" then
        shown.before[row] = (shown.before[row] or "") .. text
      elseif details.virt_text then
        shown.after[row] = (shown.after[row] or "") .. text
      end
      for _, line in ipairs(details.virt_lines or {}) do
        shown.below[#shown.below + 1] = table.concat(vim.tbl_map(function(chunk) return chunk[1] end, line))
      end
    end
    return shown
  end
  local case1 = panel_buf()
  ok(
    "each value has its parameter's name before it",
    vim.deep_equal(drawn(case1).before, { "nums =   ", "target = " }),
    vim.inspect(drawn(case1))
  )
  local hint = drawn(case1).below[#drawn(case1).below]
  ok(
    "under the case a line names the keys",
    hint == "<Leader>L +  n/N case   a add   k remove   g source   T reset   t tab   c hide",
    hint
  )

  ------------------------------------------------------------------------------------------ the case keys
  press "<Leader>Ln"
  ok(
    "<Leader>Ln shows the next case",
    vim.deep_equal(panel_lines(), { "[3,2,4]", "6" }) and has(winbar(), "Sel# Case 2 ")
  )
  press "<Leader>Ln"
  ok("and from the last the first", vim.deep_equal(panel_lines(), { "[2,7,11,15]", "9" }))
  press "<Leader>LN"
  ok("<Leader>LN shows the case before, from the first the last", vim.deep_equal(panel_lines(), { "[3,2,4]", "6" }))
  api.nvim_set_current_win(q.winid)
  press "<Leader>LN"
  ok(
    "the keys work from the solution, and leave the focus there",
    vim.deep_equal(panel_lines(), { "[2,7,11,15]", "9" }) and api.nvim_get_current_win() == q.winid
  )
  press "<Leader>Lc"
  ok("<Leader>Lc hides the panel", panel_win() == nil)
  press "<Leader>Lc"
  ok("and shows it again, with the focus", panel_win() ~= nil and api.nvim_get_current_win() == panel_win())
  press "<Leader>Lt"
  ok(
    "<Leader>Lt shows the Test Result tab, which says that nothing ran yet",
    has(winbar(), "%#LeetPanelTabSel# Test Result ")
      and vim.deep_equal(panel_lines(), {
        "No result yet: run (<Leader>Lr) or submit (<Leader>Ls).",
        "",
        "<Leader>L +  n/N case   u use the failing input   t tab   c hide",
      }),
    vim.inspect(panel_lines())
  )
  ok(
    "the result cannot be edited, and maps no key either",
    not vim.bo[panel_buf()].modifiable and #own_keys(panel_buf()) == 0
  )
  local mark = #notes
  press "<Leader>Ln"
  press "<Leader>Lu"
  ok(
    "without a result there are no cases to step through and no failing input",
    has(told_since(mark), "LeetCode: this result has no cases.")
      and has(told_since(mark), "LeetCode: there is no failing input to use"),
    told_since(mark)
  )
  press "<Leader>Lt"
  ok("<Leader>Lt again shows the Testcase tab", has(winbar(), "%#LeetPanelTabSel# Testcase "))

  ------------------------------------------------------------------------------------------- the sent text
  --- The cases of the Testcase tab, which must be on screen with its cases as tabs: each one's lines, from the
  --- first, stepping through them.
  local function shown_cases()
    api.nvim_set_current_win(panel_win())
    local function selected() return tonumber(winbar():match "Sel# Case (%d+) ") end
    while selected() ~= 1 do
      press "<Leader>Ln"
    end
    local list = {}
    repeat
      list[#list + 1] = panel_lines()
      press "<Leader>Ln"
    until selected() == 1
    return list
  end
  --- LeetCode's answers to a run: the request is taken, then `checks` in order (the last one again after that).
  local bodies = {}
  local function judging(kind, checks)
    local at = 0
    lc.says[kind] = function(req)
      -- (the plugin writes each request's body to one file: read as the request is made)
      bodies[#bodies + 1] = vim.json.decode(table.concat(vim.fn.readfile(req.body), "\n"))
      local id = kind == "submit" and { submission_id = 1234 } or { interpret_id = "runcode_1.23", test_case = "" }
      return { status = 200, body = vim.json.encode(id) }
    end
    lc.says.check = function()
      at = math.min(at + 1, #checks)
      return { status = 200, body = vim.json.encode(checks[at]) }
    end
  end
  local function run_verdict(fields)
    return vim.tbl_extend("force", {
      status_code = 10,
      lang = "python3",
      run_success = true,
      status_runtime = "0 ms",
      code_answer = { "[0,1]", "[1,2]", "[0,1]" },
      expected_code_answer = { "[0,1]", "[1,2]", "[0,1]" },
      std_output_list = { "", "", "", "" },
      compare_result = "111",
      total_correct = 3,
      total_testcases = 3,
      status_msg = "Accepted",
      state = "SUCCESS",
      submission_id = "runcode_1.23",
    }, fields or {})
  end
  --- `:Leet <command>` from the solution and the wait for its end; returns the first lines the Test Result tab
  --- had on the way, and what was told.
  local function leet(command)
    api.nvim_set_current_win(q.winid)
    local told_before, firsts = #notes, {}
    vim.cmd("Leet " .. command)
    local result_buf
    vim.wait(5000, function()
      if panel_win() and not vim.bo[panel_buf()].modifiable then
        result_buf = panel_buf()
        local first = api.nvim_buf_get_lines(result_buf, 0, 1, false)[1]
        if firsts[#firsts] ~= first then firsts[#firsts + 1] = first end
      end
      return #firsts > 0 and not Runner.running and not has(firsts[#firsts], "...")
    end, 5)
    vim.wait(100)
    return firsts, told_since(told_before)
  end

  api.nvim_set_current_win(panel_win())
  press "<Leader>Ln"
  api.nvim_buf_set_lines(panel_buf(), 1, 2, false, { "7" })
  press "<Leader>La"
  ok(
    "<Leader>La adds a copy of the case on screen as the last case, and shows it",
    bar_text() == " Testcase  Test Result     Case 1   Case 2   Case 3 "
      and has(winbar(), "Sel# Case 3 ")
      and vim.deep_equal(panel_lines(), { "[3,2,4]", "7" }),
    winbar()
  )
  api.nvim_buf_set_lines(panel_buf(), 0, 1, false, { "[5,5]  " })
  api.nvim_buf_set_lines(panel_buf(), 1, 2, false, { "10" })
  local SENT = "[2,7,11,15]\n9\n[3,2,4]\n7\n[5,5]  \n10"
  judging("interpret", {
    { state = "PENDING" },
    { state = "STARTED" },
    run_verdict {
      compare_result = "101",
      code_answer = { "[0,1]", "[0,2]", "[0,1]" },
      std_output_list = { "", "seen 3\n", "" },
    },
  })
  local third = panel_buf()
  api.nvim_set_current_win(q.winid)
  local sent_before = #lc.of "interpret"
  vim.cmd "Leet run"
  -- (in the same turn of the loop, before the plugin's runner has built its request)
  api.nvim_buf_set_lines(third, 1, 2, false, { "11" })
  wait_for("the run", function() return #lc.of "interpret" > sent_before and not Runner.running end)
  vim.wait(100)
  local body = bodies[#bodies]
  ok(
    "a run sends the cases as the panel has them, line for line",
    body.data_input == SENT,
    vim.inspect(body.data_input)
  )
  ok(
    "with the solution's code, the language and the problem, as the plugin builds them",
    has(body.typed_code, "def twoSum") and body.lang == "python3" and body.question_id == "1",
    vim.inspect(body)
  )
  ok(
    "an edit made right after :Leet run is not in what was sent",
    not has(body.data_input, "11\n") and not has(body.data_input, "\n11")
  )
  api.nvim_buf_set_lines(third, 1, 2, false, { "10" })

  ---------------------------------------------------------------------------------------------- a verdict
  ok(
    "the run shows the Test Result tab, on the first failed case",
    has(winbar(), "%#LeetPanelTabSel# Test Result ")
      and bar_text() == " Testcase  Test Result     \226\156\147 Case 1   \226\156\151 Case 2   \226\156\147 Case 3 "
      and has(winbar(), "%#LeetPanelCaseErrSel# \226\156\151 Case 2 "),
    winbar()
  )
  ok(
    "with the input that was sent, what was printed, the output and what was expected",
    vim.deep_equal(panel_lines(), {
      "Run: Wrong Answer    Runtime: 0 ms",
      "Input",
      "  nums =   [3,2,4]",
      "  target = 7",
      "Stdout",
      "  seen 3",
      "Output",
      "  [0,2]",
      "Expected",
      "  [1,2]",
      "",
      "<Leader>L +  n/N case   u use the failing input   t tab   c hide",
    }),
    table.concat(panel_lines(), "\n")
  )
  ok("the focus stayed in the solution", api.nvim_get_current_win() == q.winid)
  local function groups_on(row)
    local ns = api.nvim_get_namespaces().user_leetcode_panel
    local groups = {}
    for _, m in ipairs(api.nvim_buf_get_extmarks(panel_buf(), ns, { row, 0 }, { row, -1 }, { details = true })) do
      groups[#groups + 1] = ("%s@%d-%d"):format(m[4].hl_group, m[3], m[4].end_col)
    end
    table.sort(groups)
    return table.concat(groups, " ")
  end
  ok("the differing part of the output is marked", has(groups_on(7), "LeetPanelDiffOut@3-4"), groups_on(7))
  ok("and of what was expected", has(groups_on(9), "LeetPanelDiffExp@3-4"), groups_on(9))
  press "<Leader>Ln"
  ok(
    "<Leader>Ln steps through the result's cases",
    has(winbar(), "%#LeetPanelCaseOkSel# \226\156\147 Case 3 ") and panel_lines()[3] == "  nums =   [5,5]  ",
    winbar()
  )
  press "<Leader>LN"
  press "<Leader>Lt"
  ok(
    "<Leader>Lt goes back to the Testcase tab, on the case whose result was on screen",
    has(winbar(), "%#LeetPanelCaseSel# Case 2 ") and vim.deep_equal(panel_lines(), { "[3,2,4]", "7" }),
    winbar()
  )

  ------------------------------------------------------------------------------------- states and failures
  judging("interpret", { { state = "PENDING" }, { state = "STARTED" }, run_verdict() })
  local firsts = leet "run"
  ok(
    "a run says how far it is: sending, pending, judging, then the verdict",
    vim.deep_equal(
      firsts,
      { "Run: sending...", "Run: pending...", "Run: judging...", "Run: Accepted    Runtime: 0 ms" }
    ),
    vim.inspect(firsts)
  )
  local told
  lc.says.interpret = { fail = 7 }
  firsts, told = leet "run"
  ok(
    "a run that cannot reach LeetCode: the panel says why, in this configuration's words",
    vim.deep_equal(panel_lines(), { "Run: failed", errors.curl_failure(7), "", panel_lines()[4] }),
    vim.inspect(panel_lines())
  )
  ok("and the user is told as before", has(told, errors.curl_failure(7)), told)
  ok("nothing private is in the panel", not leaked(vim.list_extend({ winbar() }, panel_lines())))
  lc.says.interpret = { status = 429, body = stub.MARK }
  leet "run"
  ok(
    "a run LeetCode asks to wait for: the plugin's words",
    panel_lines()[1] == "Run: failed" and panel_lines()[2] == "You have attempted to run code too soon",
    vim.inspect(panel_lines())
  )
  lc.says.submit = { status = 503, body = stub.MARK }
  firsts = leet "submit"
  ok(
    "a submission that met a server error: that it may have been recorded",
    firsts[#firsts] == "Submission: failed"
      and has(panel_lines()[2], "LeetCode had a server error (HTTP 503)")
      and has(panel_lines()[2], vim.trim(errors.MAYBE_RECORDED)),
    vim.inspect(panel_lines())
  )
  ok("nothing private is in the panel then either", not leaked(vim.list_extend({ winbar() }, panel_lines())))

  -- the end of the wait for a verdict (lua/user/leetcode/plugin.lua, listener_with_end), as the panel shows it
  local keys = require "user.leetcode.keys"
  local website = { copy = keys.lhs "yank", open = keys.lhs "open" }
  judging(
    "interpret",
    { { state = "PENDING" }, { status_code = 10, state = "SUCCESS", submission_id = "runcode_1.23" } }
  )
  leet "run"
  ok(
    "a verdict leetcode.nvim cannot read ends the run, and the panel says so",
    vim.deep_equal(vim.list_slice(panel_lines(), 1, 2), { "Run: failed", errors.verdict_unreadable(website) }),
    vim.inspect(panel_lines())
  )
  ok("with the runner free for the next run", not Runner.running)
  local verdict_max_s = plugin.VERDICT_MAX_S
  plugin.VERDICT_MAX_S = 1
  judging("submit", { { state = "PENDING" }, { state = "STARTED" } })
  local checks_before, asked_at = #lc.of "check", vim.uv.hrtime()
  firsts = leet "submit"
  local waited = (vim.uv.hrtime() - asked_at) / 1e9
  ok(
    "a submission LeetCode names no verdict for ends after the limit, and the panel says where to look",
    firsts[#firsts] == "Submission: failed"
      and panel_lines()[2] == errors.no_verdict(1, website)
      and waited >= 1
      and waited < 4,
    vim.inspect { firsts, panel_lines(), waited }
  )
  ok("with the runner free", not Runner.running)
  local checks = #lc.of "check"
  ok(
    "LeetCode was asked twice in that second: it is left alone longer once it judges",
    checks - checks_before == 2,
    checks - checks_before
  )
  vim.wait(1500)
  ok("and is asked no more afterwards", #lc.of "check" == checks, #lc.of "check" - checks)
  plugin.VERDICT_MAX_S = verdict_max_s

  ----------------------------------------------------------------------------------------------- refusals
  --- `:Leet run` that must send nothing: whether nothing was sent, and what was told.
  local function refused_run()
    local sent, told_before = #lc.requests, #notes
    api.nvim_set_current_win(q.winid)
    vim.cmd "Leet run"
    vim.wait(150)
    return #lc.requests == sent and not Runner.running, told_since(told_before)
  end
  judging("interpret", { run_verdict() })
  press "<Leader>Lt"
  api.nvim_set_current_win(panel_win())
  api.nvim_buf_set_lines(panel_buf(), 2, 2, false, { "5" })
  settle()
  ok(
    "a line too many is marked as it is typed",
    drawn(panel_buf()).after[3] == "  extra line: a case has 2",
    vim.inspect(drawn(panel_buf()))
  )
  press "<Leader>Ln"
  local nothing_sent
  nothing_sent, told = refused_run()
  ok(
    "a case with a line too many is not run, and the user is told which",
    nothing_sent and has(told, "LeetCode: Case 2 has 3 lines; this problem takes 2. Not run."),
    told
  )
  ok(
    "the panel shows that case, the cursor on the extra line",
    has(winbar(), "%#LeetPanelTabSel# Testcase ")
      and has(winbar(), "Sel# Case 2 ")
      and api.nvim_win_get_cursor(panel_win())[1] == 3,
    vim.inspect { winbar(), api.nvim_win_get_cursor(panel_win()) }
  )
  api.nvim_buf_set_lines(panel_buf(), 1, 3, false, { "" })
  settle()
  ok("an empty line is marked", drawn(panel_buf()).after[2] == "  empty", vim.inspect(drawn(panel_buf())))
  nothing_sent, told = refused_run()
  ok("and not run", nothing_sent and has(told, "LeetCode: Case 2, line 2 is empty. Not run."), told)
  api.nvim_buf_set_lines(panel_buf(), 0, 2, false, { "[3,2,4" })
  settle()
  ok(
    "a missing line is drawn under the case",
    vim.deep_equal(vim.list_slice(drawn(panel_buf()).below, 1, 1), { "target = missing" }),
    vim.inspect(drawn(panel_buf()))
  )
  api.nvim_buf_set_lines(panel_buf(), 1, 1, false, { "7" })
  nothing_sent, told = refused_run()
  ok(
    "a line that is no JSON value is not run",
    nothing_sent
      and has(told, "LeetCode: Case 2, line 1 is not a JSON value (check brackets, commas and quotes). Not run."),
    told
  )
  ok("and is marked", drawn(panel_buf()).after[1] == "  not a JSON value", vim.inspect(drawn(panel_buf())))
  api.nvim_buf_set_lines(panel_buf(), 0, 1, false, { "[3,2,4]" })
  settle()
  ok("until it changes", drawn(panel_buf()).after[1] == nil, vim.inspect(drawn(panel_buf())))

  local code = api.nvim_buf_get_lines(q.bufnr, 0, -1, false)
  api.nvim_buf_set_lines(
    q.bufnr,
    0,
    -1,
    false,
    vim.tbl_filter(function(line) return not has(line, "@leet end") end, code)
  )
  mark = #notes
  nothing_sent, told = refused_run()
  ok(
    "a solution without its code markers is not run: the plugin says which is missing",
    nothing_sent and has(told, "not found"),
    told
  )
  ok("and the panel shows what it showed", has(winbar(), "%#LeetPanelTabSel# Testcase "), winbar())
  api.nvim_buf_set_lines(q.bufnr, 0, -1, false, code)

  lc.says.interpret = "held"
  api.nvim_set_current_win(q.winid)
  vim.cmd "Leet run"
  wait_for("the held run", function() return #lc.held == 1 end)
  ok("while the request is on its way the panel says so", panel_lines()[1] == "Run: sending...", panel_lines()[1])
  nothing_sent, told = refused_run()
  ok(
    "a second run meanwhile is not sent, and the user is told why",
    #lc.held == 1 and has(told, "LeetCode: a run or submission is still waiting for LeetCode's verdict."),
    told
  )
  ok("the panel still shows the first", panel_lines()[1] == "Run: sending...", panel_lines()[1])

  -- the problem closed while its run is on its way: the answer finds no panel, and must not leave the runner busy
  vim.bo[q.bufnr].modified = false
  api.nvim_set_current_win(q.winid)
  vim.cmd "q"
  wait_for("the problem to close", function() return #questions() == 0 end)
  settle()
  lc.release { status = 200, body = vim.json.encode { interpret_id = "runcode_1.23", test_case = "" } }
  lc.says.check = function() return { status = 200, body = vim.json.encode(run_verdict()) } end
  wait_for("the runner to be free", function() return not Runner.running end)
  vim.wait(100)
  q = open_problem()
  tab = api.nvim_get_current_tabpage()
  judging("interpret", { run_verdict { compare_result = "11" } })
  firsts = leet "run"
  ok(
    "a run whose problem closed before LeetCode answered leaves the runner free: the next run is sent",
    firsts[#firsts] == "Run: Accepted    Runtime: 0 ms",
    vim.inspect(firsts)
  )
  ok(
    "a reopened problem has LeetCode's examples again",
    vim.deep_equal(bodies[#bodies].data_input, "[2,7,11,15]\n9\n[3,2,4]\n6")
  )

  -------------------------------------------------------------------------------------------- submissions
  local stats = require("leetcode.config").stats
  local streaks, update_streak = 0, stats.update_streak
  stats.update_streak = function() streaks = streaks + 1 end
  local function status()
    settle()
    return plugin.problem_list().by_slug["two-sum"].status
  end
  judging("submit", {
    { state = "STARTED" },
    {
      status_code = 11,
      status_msg = "Wrong Answer",
      state = "SUCCESS",
      submission_id = "1234",
      status_runtime = "N/A",
      status_memory = "N/A",
      total_correct = 38,
      total_testcases = 57,
      last_testcase = "[3,3]\n6",
      code_output = "[0,0]",
      expected_output = "[0,1]",
      std_output = "",
      compare_result = "1110",
    },
  })
  firsts = leet "submit"
  ok(
    "a submission says how far it is, then its verdict",
    vim.deep_equal(firsts, {
      "Submission: sending...",
      "Submission: pending...",
      "Submission: judging...",
      "Submission: Wrong Answer    38 / 57 testcases passed",
    }),
    vim.inspect(firsts)
  )
  ok("a submission sends no testcases", bodies[#bodies].data_input == false, vim.inspect(bodies[#bodies].data_input))
  ok("a wrong submission shows the input it failed at", vim.deep_equal(vim.list_slice(panel_lines(), 2, 8), {
    "Last executed input",
    "  nums =   [3,3]",
    "  target = 6",
    "Output",
    "  [0,0]",
    "Expected",
    "  [0,1]",
  }) and bar_text() == " Testcase  Test Result ", table.concat(panel_lines(), "\n"))
  ok("and marks the problem as tried in the problem list", status() == "notac", status())
  press "<Leader>Lu"
  ok(
    "<Leader>Lu makes the failing input the last case, and shows it",
    bar_text() == " Testcase  Test Result     Case 1   Case 2   Case 3 "
      and has(winbar(), "Sel# Case 3 ")
      and vim.deep_equal(panel_lines(), { "[3,3]", "6" }),
    winbar()
  )
  judging("submit", {
    {
      status_code = 11,
      status_msg = "Wrong Answer",
      state = "SUCCESS",
      submission_id = "1234",
      last_testcase = "[1]\n2\n3",
    },
  })
  leet "submit"
  mark = #notes
  press "<Leader>Lu"
  ok(
    "a failing input of another number of lines is not added",
    has(told_since(mark), "LeetCode: the input has 3 lines and this problem takes 2: not added.")
      and has(winbar(), "%#LeetPanelTabSel# Test Result "),
    told_since(mark)
  )
  judging("submit", {
    {
      status_code = 10,
      status_msg = "Accepted",
      state = "SUCCESS",
      submission_id = "1234",
      status_runtime = "0 ms",
      status_memory = "17.9 MB",
      total_correct = 57,
      total_testcases = 57,
      runtime_percentile = 100,
      memory_percentile = 85.1234,
      compare_result = ("1"):rep(57),
    },
  })
  leet "submit"
  ok(
    "an accepted submission",
    vim.deep_equal(vim.list_slice(panel_lines(), 1, 4), {
      "Submission: Accepted",
      "57 / 57 testcases passed",
      "Runtime   0 ms   Beats 100.00%",
      "Memory    17.9 MB   Beats 85.12%",
    }),
    table.concat(panel_lines(), "\n")
  )
  ok("marks the problem solved in the problem list", status() == "ac", status())
  ok("and updates the streak", streaks == 1, streaks)
  stats.update_streak = update_streak

  -- a verdict made to do harm: nothing of it reaches the winbar or a message
  -- (the verdict's name without the private mark: leetcode.nvim itself says it in its spinner's notification)
  local HOSTILE_NAME = "%{system('touch /tmp/owned')}%#Error# \226\128\174 vim: set ft=sh:"
  local HOSTILE = HOSTILE_NAME .. " " .. stub.MARK
  judging("interpret", {
    run_verdict {
      status_code = 15,
      status_msg = HOSTILE_NAME,
      full_runtime_error = HOSTILE .. "\nline two",
      std_output_list = { HOSTILE },
      compare_result = vim.NIL,
    },
  })
  mark = #notes
  leet "run"
  ok(
    "LeetCode's text is in the result's lines only, with its hidden characters spelled out",
    has(panel_lines()[1], "Run: %{system('touch /tmp/owned')}%#Error# <U+202E> vim: set ft=sh:")
      and panel_lines()[3] == "  line two",
    vim.inspect(panel_lines())
  )
  ok("the winbar has none of it", bar_text() == " Testcase  Test Result ", winbar())
  judging("interpret", {
    run_verdict { code_answer = { HOSTILE, "x" }, expected_code_answer = { HOSTILE, "y" }, compare_result = "10" },
  })
  leet "run"
  ok(
    "nor of a case's output",
    bar_text() == " Testcase  Test Result     \226\156\147 Case 1   \226\156\151 Case 2   Case 3 ",
    winbar()
  )

  ------------------------------------------------------------------------------------- labels under editing
  press "<Leader>Lt"
  api.nvim_set_current_win(panel_win())
  while not has(winbar(), "Sel# Case 1 ") do
    press "<Leader>Ln"
  end
  local editing = panel_buf()
  local function labels_right(after)
    settle()
    local lines, shown = api.nvim_buf_get_lines(editing, 0, -1, false), drawn(editing)
    local right = true
    for row = 1, #lines do
      local label = ({ "nums =   ", "target = " })[row]
      right = right and shown.before[row] == label
      if row > 2 then right = right and shown.after[row] == "  extra line: a case has 2" end
    end
    for row in pairs(shown.before) do
      right = right and row <= math.min(#lines, 2)
    end
    ok(
      ("after %s every line has its own label, and extra lines their note"):format(after),
      right,
      vim.inspect { lines, shown }
    )
  end
  local function normal(typed) vim.cmd.normal { args = { vim.keycode(typed) }, bang = true } end
  api.nvim_win_set_cursor(panel_win(), { 1, 0 })
  normal "dd"
  labels_right "dd"
  normal "p"
  labels_right "p"
  normal "u"
  labels_right "u"
  normal "<C-r>"
  labels_right "<C-r>"
  normal "ggVGy"
  normal "Vp"
  labels_right "a linewise paste of two lines over one"
  normal "osome text<Esc>"
  labels_right "o and text"
  normal "uuuuuu"
  labels_right "undoing all of it"
  ok(
    "undo goes back to the example, not to an empty case",
    vim.deep_equal(api.nvim_buf_get_lines(editing, 0, -1, false), { "[2,7,11,15]", "9" }),
    vim.inspect(api.nvim_buf_get_lines(editing, 0, -1, false))
  )

  ---------------------------------------------------------------------------------------- remove and reset
  asked = {}
  answering("No", function() press "<Leader>Lk" end)
  ok(
    "<Leader>Lk asks first, No first",
    #asked == 1 and vim.deep_equal(asked[1].items, { "No", "Yes" }) and asked[1].prompt == "Remove case 1?",
    vim.inspect(asked)
  )
  ok("and No removes nothing", bar_text() == " Testcase  Test Result     Case 1   Case 2   Case 3 ", bar_text())
  answering("Yes", function() press "<Leader>Lk" end)
  ok(
    "Yes removes the case on screen and shows the next",
    bar_text() == " Testcase  Test Result     Case 1   Case 2 " and vim.deep_equal(panel_lines(), { "[3,2,4]", "6" }),
    vim.inspect { bar_text(), panel_lines() }
  )
  ok("the removed case's buffer is gone", not api.nvim_buf_is_valid(editing))
  answering("Yes", function() press "<Leader>Lk" end)
  mark = #notes
  answering("Yes", function() press "<Leader>Lk" end)
  ok(
    "the last case is not removed",
    bar_text() == " Testcase  Test Result     Case 1 "
      and has(told_since(mark), "LeetCode: a run needs at least one testcase."),
    told_since(mark)
  )
  for _ = 1, 19 do
    press "<Leader>La"
  end
  mark = #notes
  press "<Leader>La"
  ok(
    "there are at most 20 cases",
    #shown_cases() == 20 and has(told_since(mark), "LeetCode: at most 20 testcases."),
    told_since(mark)
  )
  ok(
    "of which a narrow winbar shows those around the one on screen",
    has(bar_text(), "\226\128\166") and api.nvim_strwidth(bar_text()) <= api.nvim_win_get_width(panel_win()),
    bar_text()
  )
  asked = {}
  answering("No", function() press "<Leader>LT" end)
  ok(
    "<Leader>LT asks first, and No keeps the cases",
    #asked == 1 and asked[1].prompt == "Reset the testcases to the examples?" and #shown_cases() == 20,
    vim.inspect(asked)
  )
  answering("Yes", function() press "<Leader>LT" end)
  ok(
    "Yes makes them LeetCode's examples again",
    vim.deep_equal(shown_cases(), { { "[2,7,11,15]", "9" }, { "[3,2,4]", "6" } }),
    vim.inspect(shown_cases())
  )

  ------------------------------------------------------------------------------------------- the raw form
  api.nvim_set_current_win(panel_win())
  while not has(winbar(), "Sel# Case 2 ") do
    press "<Leader>Ln"
  end
  press "<Leader>Lg"
  ok(
    "<Leader>Lg shows every case as one text, an empty line between cases",
    vim.deep_equal(panel_lines(), { "[2,7,11,15]", "9", "", "[3,2,4]", "6" })
      and bar_text() == " Testcase  Test Result     Source ",
    vim.inspect { panel_lines(), bar_text() }
  )
  ok("with the cursor on the case that was on screen", api.nvim_win_get_cursor(panel_win())[1] == 4)
  ok(
    "each case's first line says which case it is",
    vim.deep_equal(drawn(panel_buf()).after, { [1] = "  Case 1", [4] = "  Case 2" }),
    vim.inspect(drawn(panel_buf()))
  )
  mark = #notes
  press "<Leader>Ln"
  press "<Leader>La"
  answering("Yes", function() press "<Leader>Lk" end)
  ok(
    "there the keys of single cases say to edit the text or go back to the tabs",
    select(2, told_since(mark):gsub("the cases are shown as source", "")) == 3,
    told_since(mark)
  )
  api.nvim_buf_set_lines(panel_buf(), 5, 5, false, { "", "", "[1,2]" })
  mark = #notes
  press "<Leader>Lg"
  ok(
    "a raw form that is no whole number of cases is not left",
    bar_text() == " Testcase  Test Result     Source "
      and has(
        told_since(mark),
        "LeetCode: The source has 5 lines; this problem takes 2 per case. Fix it before leaving the source."
      ),
    told_since(mark)
  )
  nothing_sent, told = refused_run()
  ok("nor run", nothing_sent and has(told, "The source has 5 lines; this problem takes 2 per case. Not run."), told)
  api.nvim_buf_set_lines(panel_buf(), 8, 8, false, { "3" })
  judging("interpret", { run_verdict() })
  leet "run"
  ok(
    "a run from the raw form sends its lines without the empty ones",
    bodies[#bodies].data_input == "[2,7,11,15]\n9\n[3,2,4]\n6\n[1,2]\n3",
    vim.inspect(bodies[#bodies].data_input)
  )
  press "<Leader>Lt"
  api.nvim_set_current_win(panel_win())
  api.nvim_win_set_cursor(panel_win(), { 6, 0 })
  press "<Leader>Lg"
  ok(
    "<Leader>Lg again cuts the text into cases, and shows the one the cursor was at",
    bar_text() == " Testcase  Test Result     Case 1   Case 2   Case 3 "
      and has(winbar(), "Sel# Case 3 ")
      and vim.deep_equal(panel_lines(), { "[1,2]", "3" }),
    vim.inspect { bar_text(), panel_lines() }
  )

  ------------------------------------------------------------------------------- nothing asked of LeetCode
  local asked_before = #lc.requests
  press "<Leader>Lc"
  press "<Leader>Lc"
  press "<Leader>Lt"
  press "<Leader>Lt"
  press "<Leader>Ln"
  press "<Leader>La"
  answering("Yes", function() press "<Leader>Lk" end)
  press "<Leader>Lg"
  press "<Leader>Lg"
  answering("Yes", function() press "<Leader>LT" end)
  ok("the panel's keys ask nothing of LeetCode", #lc.requests == asked_before, #lc.requests - asked_before)
  ok(
    "opening a problem asked for the problem alone",
    #vim.tbl_filter(
        function(req) return req.kind ~= "question" end,
        vim.list_slice(lc.requests, requests_before_open + 1, requests_before_open + 1)
      ) == 0
  )

  -------------------------------------------------------------------------------------- another language
  api.nvim_set_current_win(panel_win())
  press "<Leader>La"
  local console_before, python3_buf = q.console, q.bufnr
  q:change_lang "python"
  wait_for("Python 2", function() return q.lang == "python" and q.bufnr ~= python3_buf end)
  settle()
  ok("another language of the problem keeps its console", q.console == console_before)
  ok("and its panel, with its cases", bar_text() == " Testcase  Test Result     Case 1   Case 2   Case 3 ", bar_text())
  q:change_lang "python3"
  wait_for("Python 3 again", function() return q.lang == "python3" and q.bufnr == python3_buf end)

  ------------------------------------------------------------------------------------------- highlights
  vim.cmd.colorscheme "habamax"
  local function defined(group) return next(api.nvim_get_hl(0, { name = group })) ~= nil end
  ok(
    "the panel's colours are there after a change of colourscheme",
    defined "LeetPanelTabSel" and defined "LeetPanelValue" and api.nvim_get_hl(0, { name = "LeetPanelAccepted" }).bold,
    vim.inspect(api.nvim_get_hl(0, { name = "LeetPanelAccepted" }))
  )

  --------------------------------------------------------------------------------------------- lifecycle
  local function panel_bufs()
    return vim.tbl_filter(
      function(buf) return api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == panel.FILETYPE end,
      api.nvim_list_bufs()
    )
  end
  --- After a close of the problem `closed_tab` was in: the wait, and that nothing of its panel is left.
  local function gone(case, closed_tab)
    wait_for(case .. ": the problem to close", function() return #questions() == 0 end)
    vim.wait(100)
    ok(case .. ": the problem's tab is gone", not api.nvim_tabpage_is_valid(closed_tab))
    ok(case .. ": no buffer of the panel is left", #panel_bufs() == 0, vim.inspect(panel_bufs()))
    ok(case .. ": without an error", vim.v.errmsg == "" and not has(stub.messages(), "E855"), vim.v.errmsg)
  end
  local function reopened()
    q = open_problem()
    tab = api.nvim_get_current_tabpage()
    vim.v.errmsg = ""
    return tab
  end
  vim.bo[q.bufnr].modified = false
  vim.v.errmsg = ""
  api.nvim_set_current_win(q.winid)
  vim.cmd "q"
  gone(":q in the solution", tab)

  reopened()
  local view = require "user.leetcode.tree.view"
  vim.cmd "Leet desc"
  view.toggle()
  wait_for("the Problems view", function()
    return vim
      .iter(api.nvim_tabpage_list_wins(tab))
      :any(function(win) return vim.bo[api.nvim_win_get_buf(win)].filetype == "neo-tree" end)
  end)
  -- (neo-tree's setup silences an error about netrw's group, which stays in v:errmsg)
  vim.v.errmsg = ""
  api.nvim_set_current_win(q.winid)
  vim.cmd "q"
  gone(":q in the solution, with the Problems view shown and the description hidden", tab)

  reopened()
  press "<Leader>x"
  gone("<Leader>x", tab)

  reopened()
  api.nvim_set_current_win(panel_win())
  vim.cmd "q"
  ok(
    ":q in the panel closes the panel alone",
    panel_win() == nil and #questions() == 1 and api.nvim_get_current_win() == q.winid
  )
  press "<Leader>Lc"
  ok("and <Leader>Lc shows it again, with its cases", vim.deep_equal(panel_lines(), { "[2,7,11,15]", "9" }))
  api.nvim_set_current_win(q.winid)
  vim.cmd "only"
  ok("<C-w>o in the solution closes the panel, and the problem stays", panel_win() == nil and #questions() == 1)
  press "<Leader>Lc"
  api.nvim_win_set_height(panel_win(), 5)
  press "<Leader>Lc"
  press "<Leader>Lc"
  ok("a panel shown again has the height it was hidden with", api.nvim_win_get_height(panel_win()) == 5)

  -- two problems opened one after the other, as Last Session opens them: each panel in its own tab
  lc.questions["3sum"] = stub.question_like { id = "15", frontend_id = "15", title = "3Sum", title_slug = "3sum" }
  lc.says.question = "by_slug"
  local second = open_problem(stub.problem_entry("todo", lc.questions["3sum"]))
  local second_tab = api.nvim_get_current_tabpage()
  ok(
    "a second problem has a panel of its own, in its own tab",
    panel.window(second_tab) ~= nil
      and panel.window(second_tab) ~= panel.window(tab)
      and api.nvim_win_get_tabpage(panel.window(second_tab)) == second_tab
      and second.console ~= q.console
  )
  -- a problem whose testcases are one text: LeetCode names no parameters, and its examples differ in length
  lc.questions["free-text"] = stub.question_like {
    id = "2",
    frontend_id = "2",
    title = "Free Text",
    title_slug = "free-text",
    meta_data = "no metadata",
    testcase_list = { "abc\ndef", "x" },
  }
  vim.o.lines = 24
  local free = open_problem(stub.problem_entry("todo", lc.questions["free-text"]))
  local free_tab = api.nvim_get_current_tabpage()
  ok("(the solution's window is now lower than 24 lines)", api.nvim_win_get_height(free.winid) < 24)
  ok("under a low solution window the panel does not show by itself", panel.window(free_tab) == nil)
  press "<Leader>Lc"
  local free_buf = api.nvim_win_get_buf(panel.window(free_tab))
  ok("and <Leader>Lc shows it", api.nvim_get_current_win() == panel.window(free_tab))
  ok(
    "testcases that are one text are shown as that text, an empty line between the examples",
    vim.deep_equal(api.nvim_buf_get_lines(free_buf, 0, -1, false), { "abc", "def", "", "x" })
      and vim.wo[panel.window(free_tab)].winbar:find(" Source ", 1, true) ~= nil,
    vim.inspect(api.nvim_buf_get_lines(free_buf, 0, -1, false))
  )
  ok(
    "without labels or case marks",
    vim.deep_equal(
      drawn(free_buf),
      { before = {}, after = {}, below = { "", "<Leader>L +  T reset   t tab   c hide" } }
    ),
    vim.inspect(drawn(free_buf))
  )
  mark = #notes
  press "<Leader>Lg"
  press "<Leader>Ln"
  press "<Leader>La"
  ok(
    "the keys of single cases say that there are none",
    select(2, told_since(mark):gsub("this problem's testcases are one text", "")) == 3,
    told_since(mark)
  )
  judging("interpret", { run_verdict { compare_result = "11" } })
  api.nvim_set_current_win(free.winid)
  local runs = #bodies
  vim.cmd "Leet run"
  wait_for("the run of the text", function() return #bodies > runs and not Runner.running end)
  ok(
    "a run sends the text's lines",
    bodies[#bodies].data_input == "abc\ndef\nx",
    vim.inspect(bodies[#bodies].data_input)
  )
  vim.o.lines = 50

  api.nvim_set_current_win(menu_win)
  mark = #notes
  require("user.leetcode.panel").act "next_case"
  ok(
    "in a tab without a problem the keys' action says so",
    has(told_since(mark), "LeetCode: no problem is open in this tab.")
  )
  vim.v.errmsg = ""
  vim.cmd "Leet exit"
  wait_for("LeetCode to close", function() return plugin.menu_buffer() == nil and #questions() == 0 end)
  vim.wait(100)
  ok(
    ":Leet exit leaves no tab, window or buffer of a panel",
    #panel_bufs() == 0 and #api.nvim_list_tabpages() == 1 and vim.v.errmsg == "",
    vim.inspect { panel_bufs(), #api.nvim_list_tabpages(), vim.v.errmsg }
  )
  ok("and nothing of its autocommands", vim.fn.exists "#user_leetcode_panel" == 0)

  ------------------------------------------------------------------------------------------------ end
  local texts = vim.tbl_map(function(note) return note.msg end, notes)
  texts[#texts + 1] = stub.messages()
  ok("no notification or message holds a secret", not leaked(texts), leaked(texts))
  ok(
    "the panel never failed in one of the plugin's callbacks",
    not has(table.concat(texts, "\n"), "the testcase panel failed"),
    table.concat(texts, "\n")
  )
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

harness.finish(run, err)
