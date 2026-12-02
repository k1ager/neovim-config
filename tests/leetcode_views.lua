-- The LeetCode views inside the whole configuration (lua/user/leetcode/pane/, and what they use of
-- lua/user/leetcode/plugin.lua): the requests of our own, the views in the description's window with its look
-- and back, the editorial with its code blocks and links, the submissions with their pages, loading one into
-- the solution, the diff and the failing input, the community's solutions, and what closing leaves.
--   tests/run.sh leetcode_views
-- prints "ok: N checks", or what failed and exits with 1. Run it after changing those files, and before you keep
-- an update of leetcode.nvim in lazy-lock.json.
-- Nothing here reaches the network: LeetCode is the stand-in of tests/leetcode_stub.lua, whose answers are built
-- from what LeetCode's schema says of them, not recorded from LeetCode.
-- Left to check by hand, signed in: each view beside the website's page (an editorial with code blocks and
-- formulas, a locked one, a solution written as one line of escapes); that the queries are still LeetCode's
-- (a view that says "LeetCode's API has changed" names the one that is not); the language filter of the
-- solutions in Go and C; p, d and the failing input of a real submission.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
-- (this test writes leetcode.nvim's cookie file and solution files in Neovim's cache and data directories)
stub.refuse_outside_run_sh "leetcode_views"
local has, secret, leaked, MARK = stub.has, stub.secret, stub.leaked, stub.MARK
local api = vim.api

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end
local function settle() vim.wait(40) end
--- What the user was told since `mark` notifications, as one text.
local function told_since(mark)
  return table.concat(vim.tbl_map(function(note) return note.msg end, vim.list_slice(notes, mark + 1)), "\n")
end

local opened = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.open = function(url)
  opened[#opened + 1] = url
  return nil, nil
end

local lc = stub.install()
lc.says.question = "question"

-- Text that would do harm where text is evaluated, read as Markdown or shown as it is.
local EVIL = "%{system('x')} " .. MARK .. " [a](javascript:x)"

local run, err = xpcall(function()
  local plugin = require "user.leetcode.plugin"
  local pane = require "user.leetcode.pane"
  local panel = require "user.leetcode.panel"
  local pages = require "user.leetcode.pages"
  local buffers = require "user.leetcode.buffers"
  local queries = require "user.leetcode.queries"

  vim.o.lines, vim.o.columns = 50, 180
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile(
    { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-views", secret "sess-views") },
    cookie_file
  )
  vim.cmd "Leet"
  wait_for("the sign-in", plugin.signed_in)
  local Question = require "leetcode-ui.question"
  local config = require "leetcode.config"
  local function questions() return _G._Lc_state.questions end
  stub.write_problem_list { stub.problem_entry "todo" }
  local function open_problem()
    local count = #questions()
    Question(stub.problem_entry "todo"):mount()
    wait_for("the problem", function() return #questions() == count + 1 end)
    settle()
    return questions()[#questions()]
  end
  local q = open_problem()
  local tab = api.nvim_get_current_tabpage()

  local function left_win() return (assert(plugin.description_window(tab), "the left window is not shown")) end
  local function left_buf() return api.nvim_win_get_buf(left_win()) end
  local function left_lines() return api.nvim_buf_get_lines(left_buf(), 0, -1, false) end
  local function left_text() return table.concat(left_lines(), "\n") end
  local function shows(piece)
    return function() return plugin.description_window(tab) ~= nil and has(left_text(), piece) end
  end
  --- The winbar of the left window, without its highlight items.
  local function bar_text() return (vim.wo[left_win()].winbar:gsub("%%#[%w_]+#", "")) end
  local function lit() return vim.wo[left_win()].winbar:match "%%#TabLineSel# (%a+) " end
  --- The keys line of the view in the left window.
  local function hint()
    local ns = api.nvim_get_namespaces().user_leetcode_pane
    for _, mark in ipairs(api.nvim_buf_get_extmarks(left_buf(), ns, 0, -1, { details = true })) do
      if mark[4].virt_text and mark[4].virt_text_pos == "inline" then return mark[4].virt_text[1][1] end
    end
  end
  --- Presses the key `lhs` of the current buffer.
  local function press(lhs)
    local map = vim.fn.maparg(lhs, "n", false, true)
    assert(map.buffer == 1 and map.callback, "no key " .. lhs .. " in buffer " .. api.nvim_buf_get_name(0))
    map.callback()
    settle()
  end
  --- Puts the cursor of the left window, which gets the focus, on the first line that holds `piece`.
  local function go_to(piece)
    for number, line in ipairs(left_lines()) do
      local col = line:find(piece, 1, true)
      if col then
        api.nvim_set_current_win(left_win())
        api.nvim_win_set_cursor(left_win(), { number, col - 1 })
        return
      end
    end
    error(("no line of the view holds %q:\n%s"):format(piece, left_text()))
  end
  local function count(kind) return #lc.of(kind) end
  local function last(kind) return lc.of(kind)[count(kind)] end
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
  local function reader_bufs()
    return vim.tbl_filter(function(buf) return vim.bo[buf].filetype == pane.FILETYPE end, api.nvim_list_bufs())
  end
  local function window_options(win, names)
    local values = {}
    for _, name in ipairs(names) do
      values[name] = api.nvim_get_option_value(name, { win = win })
    end
    return values
  end

  ------------------------------------------------------------------------------------- requests of our own
  local function ask(operation, partial)
    local got
    plugin.graphql(
      ("query %s($x: Int) { x }"):format(operation),
      { x = 1 },
      function(data, reason) got = { data = data, reason = reason } end,
      partial
    )
    wait_for("the answer", function() return got ~= nil end)
    return got
  end
  lc.says.submissionList = { status = 500, body = MARK }
  local failed = ask "submissionList"
  ok(
    "a server error is one request, not the plugin's six, and gives a text of ours",
    count "submissionList" == 1
      and failed.data == nil
      and failed.reason == "LeetCode had a server error (HTTP 500). Try again later.",
    vim.inspect { count "submissionList", failed }
  )
  local sent = last "submissionList"
  ok(
    "a request of ours has curl's time limit of 20 seconds, the guards' error handler and the session's cookie",
    vim.deep_equal(sent.raw, { "--max-time", "20" }) and sent.on_error and has(sent.cookie, secret "sess-views"),
    vim.inspect { sent.raw, sent.on_error }
  )
  lc.says.submissionList = { status = 200, body = vim.json.encode { errors = { { message = MARK } }, data = vim.NIL } }
  ok("an answer of GraphQL errors gives a text of ours", ask("submissionList").reason == plugin.GRAPHQL_ERROR)
  lc.says.submissionList =
    { status = 200, body = vim.json.encode { errors = { { message = MARK } }, data = { x = 1 } } }
  ok(
    "also with data beside the errors, unless the caller takes what LeetCode could resolve",
    ask("submissionList").reason == plugin.GRAPHQL_ERROR and vim.deep_equal(ask("submissionList", true).data, { x = 1 })
  )
  lc.says.submissionList = { status = 200, body = vim.json.encode { data = "text" } }
  ok("an answer without data gives a text of ours", ask("submissionList").reason == plugin.UNEXPECTED_ANSWER)
  lc.says.submissionList = {
    status = 400,
    body = vim.json.encode { errors = { { message = 'Cannot query field "x" on type "Y". ' .. MARK } } },
  }
  ok(
    "a query LeetCode's schema no longer has says that its API changed",
    has(ask("submissionList").reason, "LeetCode's API has changed (HTTP 400)"),
    ask("submissionList").reason
  )
  local before_other_site = #lc.requests
  config.domain = "cn"
  local refused = ask "submissionList"
  config.domain = "com"
  ok(
    "nothing is sent to another site than leetcode.com",
    refused.reason == plugin.ONLY_COM and #lc.requests == before_other_site,
    vim.inspect(refused)
  )

  ------------------------------------------------------------------------------------------- the editorial
  local ARTICLE = table.concat({
    "[TOC]",
    "## Approach",
    "Use a map. See [the docs](https://example.com/docs) and [bad](javascript:alert(1)). $O(n^2)$",
    '<iframe src="https://leetcode.com/playground/abc123/shared"></iframe>',
    "---",
    "Done " .. EVIL,
    "vim: set tw=3 sw=7 :",
  }, "\n")
  local editorial = { canSee = true, title = "Two Sum " .. EVIL, content = ARTICLE }
  lc.says.officialSolution = function() return stub.graphql { ugcArticleOfficialSolutionArticle = editorial } end
  local playground = stub.graphql {
    p1 = { { langSlug = "cpp", code = "int a;" }, { langSlug = "python3", code = "a = 1\nb = 2" } },
  }
  lc.says.playgroundCodes = function() return playground end

  local description_buf = q.description.bufnr
  local LOOK = vim.tbl_keys(plugin.DESCRIPTION_LOOK)
  local description_look = window_options(left_win(), vim.list_extend({ "winbar", "conceallevel", "winfixbuf" }, LOOK))
  ok(
    "the description's window has the look plugin.lua says it has",
    vim.deep_equal(window_options(left_win(), LOOK), plugin.DESCRIPTION_LOOK),
    vim.inspect(window_options(left_win(), LOOK))
  )
  local requests_before = #lc.requests
  api.nvim_set_current_win(q.winid)
  press "<Leader>Le"
  wait_for("the editorial", shows "a = 1")
  local view_buf = left_buf()
  ok(
    "<Leader>Le asks for the editorial, then for all of its code blocks at once",
    count "officialSolution" == 1 and count "playgroundCodes" == 1 and #lc.requests == requests_before + 2,
    #lc.requests - requests_before
  )
  ok(
    "by the problem's name and the blocks' ids",
    vim.deep_equal(stub.variables(last "officialSolution"), { questionSlug = "two-sum" })
      and vim.deep_equal(stub.variables(last "playgroundCodes"), { u1 = "abc123" }),
    vim.inspect { stub.variables(last "officialSolution"), stub.variables(last "playgroundCodes") }
  )
  ok(
    "it is shown where the description was, with the cursor in it",
    view_buf ~= description_buf and api.nvim_get_current_win() == left_win() and left_win() == q.description.winid
  )
  ok(
    "in a buffer of the views' own kind: no file, read-only, without modelines",
    vim.bo[view_buf].filetype == pane.FILETYPE
      and vim.bo[view_buf].buftype == "nofile"
      and not vim.bo[view_buf].modifiable
      and not vim.bo[view_buf].modeline
      and buffers.kind(view_buf) == "pane"
  )
  ok(
    "a modeline in the article sets nothing",
    has(left_text(), "vim: set tw=3 sw=7 :") and vim.bo[view_buf].textwidth ~= 3 and vim.bo[view_buf].shiftwidth ~= 7,
    vim.inspect { vim.bo[view_buf].textwidth, vim.bo[view_buf].shiftwidth }
  )
  ok(
    "the window's bar names the four pages, this one lit, and nothing of LeetCode's",
    bar_text() == " Description  Editorial  Solutions  Submissions " and lit() == "Editorial",
    vim.wo[left_win()].winbar
  )
  ok(
    "the window keeps the description's look and its buffer; Markdown's marks are hidden but on the cursor's line",
    vim.deep_equal(window_options(left_win(), LOOK), plugin.DESCRIPTION_LOOK)
      and vim.wo[left_win()].winfixbuf
      and vim.wo[left_win()].conceallevel == 2
      and vim.wo[left_win()].concealcursor == "",
    vim.inspect(window_options(left_win(), { "winfixbuf", "conceallevel", "concealcursor" }))
  )
  ok("Neovim's Markdown highlighting runs in it", vim.treesitter.highlighter.active[view_buf] ~= nil)
  ok(
    "the view has the <Leader>L keys of a problem, and its own",
    vim.fn.maparg("<Leader>Lr", "n", false, true).buffer == 1
      and vim.fn.maparg("<Leader>Lh", "n", false, true).buffer == 1
      and vim.fn.maparg("q", "n", false, true).buffer == 1
      and vim.fn.maparg("gx", "n", false, true).buffer == 1
  )
  ok("its keys are named above it", has(hint() or "", "c copy code") and has(hint(), "R reload"), hint())
  local text = left_text()
  ok(
    "the article is Markdown: its links lead to http or https, its code is in the solution's language",
    has(text, "[the docs](https://example.com/docs) and [bad]. O(n²)")
      and not has(text, "javascript")
      and not has(text, "[TOC]")
      and has(text, "```python\na = 1\nb = 2\n```"),
    text
  )
  ok(
    "the title is LeetCode's text, made harmless as the article is",
    has(text, "# Two Sum %{system('x')}") and has(text, "[a]"),
    left_lines()[3]
  )

  go_to "b = 2"
  local told = #notes
  vim.fn.setreg('"', "")
  press "c"
  ok(
    "c copies the code block under the cursor, and says so in words of ours",
    vim.fn.getreg '"' == "a = 1\nb = 2" and told_since(told) == "LeetCode: copied the Python3 code (2 lines).",
    vim.inspect { vim.fn.getreg '"', told_since(told) }
  )
  go_to "## Approach"
  vim.fn.setreg('"', "")
  press "c"
  ok("or the next one below it", vim.fn.getreg '"' == "a = 1\nb = 2")
  answering("cpp", function() press "C" end)
  ok(
    "C asks which of the block's languages to show, and shows it without a request",
    vim.deep_equal(asked[#asked].items, { "cpp", "python3" })
      and has(left_text(), "```cpp\nint a;\n```")
      and #lc.requests == requests_before + 2,
    left_text()
  )
  go_to "the docs"
  press "gx"
  ok("gx opens the link under the cursor", vim.deep_equal(opened, { "https://example.com/docs" }), vim.inspect(opened))
  go_to "## Approach"
  told = #notes
  press "gx"
  ok("and nothing where there is none", #opened == 1 and has(told_since(told), "no link under the cursor"))
  told = #notes
  pages.open_link("javascript:alert(1) " .. MARK)
  pages.open_link "file:///etc/passwd"
  ok(
    "an address that is not http or https is not opened, and not quoted",
    #opened == 1 and told_since(told) == ("LeetCode: only http and https links are opened.\n"):rep(2):sub(1, -2),
    told_since(told)
  )

  press "<Leader>Le"
  ok(
    "<Leader>Le again puts the description back, with its own look",
    left_buf() == description_buf
      and vim.deep_equal(window_options(left_win(), vim.tbl_keys(description_look)), description_look)
      and plugin.description_shown(tab),
    vim.inspect { window_options(left_win(), vim.tbl_keys(description_look)), description_look }
  )
  ok("and the view's buffer is gone", #reader_bufs() == 0, vim.inspect(reader_bufs()))
  api.nvim_set_current_win((assert(panel.window(tab), "the panel is not shown")))
  press "<Leader>Le"
  ok(
    "from the testcase panel too; a second time asks nothing and keeps the language picked",
    api.nvim_get_current_win() == left_win() and has(left_text(), "int a;") and #lc.requests == requests_before + 2
  )
  press "q"
  ok("q puts the description back", left_buf() == description_buf)

  vim.cmd "Leet desc"
  settle()
  ok("(the description is hidden)", plugin.description_window(tab) == nil)
  api.nvim_set_current_win(q.winid)
  press "<Leader>Le"
  ok(
    "with the description hidden the view opens its window",
    plugin.description_window(tab) ~= nil and has(left_text(), "int a;")
  )
  api.nvim_set_current_win(q.winid)
  press "<Leader>Ld"
  ok("<Leader>Ld with a view shown puts the description back", left_buf() == description_buf)
  press "<Leader>Ld"
  ok("and without one hides it, as before", plugin.description_window(tab) == nil)
  press "<Leader>Ld"
  ok("or shows it", plugin.description_shown(tab))

  press "<Leader>Le"
  editorial = { canSee = false, title = "Two Sum", content = "a teaser " .. MARK }
  press "R"
  wait_for("the locked editorial", shows "LeetCode Premium")
  ok(
    "R asks again; a locked editorial says so and shows nothing of it",
    count "officialSolution" == 2 and count "playgroundCodes" == 1 and not has(left_text(), "teaser"),
    left_text()
  )
  editorial = vim.NIL
  press "R"
  wait_for("no editorial", shows "This problem has no editorial.")
  lc.says.officialSolution = { status = 500, body = MARK }
  press "R"
  wait_for("the failure", shows "Could not load the editorial")
  ok(
    "a failure is said in the view, in words of ours",
    has(
      left_text(),
      "Could not load the editorial: LeetCode had a server error (HTTP 500). Try again later. R tries again."
    ),
    left_text()
  )
  lc.says.officialSolution = function() return stub.graphql { ugcArticleOfficialSolutionArticle = { canSee = true } } end
  press "R"
  wait_for("the unreadable answer", shows "unexpected shape")
  ok(
    "an answer of another shape names the field, by our name for it",
    has(left_text(), "LeetCode sent an answer of an unexpected shape (ugcArticleOfficialSolutionArticle.content)."),
    left_text()
  )
  editorial = { canSee = true, title = "Two Sum", content = ARTICLE }
  lc.says.officialSolution = function() return stub.graphql { ugcArticleOfficialSolutionArticle = editorial } end
  playground = { status = 500, body = MARK }
  press "R"
  wait_for("the article without its code", shows "Code block not loaded")
  ok(
    "when only the code blocks fail the article is shown, each block saying why it is not",
    has(left_text(), "*Code block not loaded: LeetCode had a server error (HTTP 500). Try again later. R tries again.*")
      and has(left_text(), "Use a map."),
    left_text()
  )
  playground = { status = 200, body = vim.json.encode { errors = { { message = MARK } }, data = { p1 = vim.NIL } } }
  press "R"
  wait_for("the article without that block", shows "Code block not available")
  ok("a block LeetCode has no code for says so", has(left_text(), "*Code block not available.*"))
  local before_held = #lc.requests
  lc.says.officialSolution = "held"
  press "R"
  press "R"
  ok(
    "R while the answer is awaited asks nothing more",
    #lc.requests == before_held + 1 and has(left_text(), "Loading the editorial")
  )
  press "q"
  lc.release(stub.graphql { ugcArticleOfficialSolutionArticle = vim.NIL })
  settle()
  ok("an answer that arrives with the description shown leaves it shown", left_buf() == description_buf)
  press "<Leader>Le"
  ok(
    "and is there the next time",
    has(left_text(), "This problem has no editorial.") and #lc.requests == before_held + 1
  )
  press "q"

  --------------------------------------------------------------------------------------- the submissions
  local now = os.time()
  local function row(id, status, verdict, fields)
    return vim.tbl_extend("force", {
      id = id,
      status = status,
      statusDisplay = verdict,
      lang = "python3",
      langName = "Python3",
      runtime = "52 ms",
      memory = "17.9 MB",
      timestamp = tostring(now - 7300),
      isPending = "Not Pending",
    }, fields or {})
  end
  local PAGES = {
    [0] = {
      lastKey = "key-1",
      hasNext = true,
      submissions = {
        row("101", 10, "Accepted"),
        row("102", 11, "Wrong Answer " .. EVIL),
        row("103", 15, "Runtime Error", { lang = "cpp", langName = "C++" }),
        row("104", 10, "Accepted"),
        row("105", 10, "Accepted"),
        row("106", vim.NIL, "Pending", { isPending = "Pending" }),
        row("107", 10, "Accepted"),
      },
    },
    [7] = {
      lastKey = "key-2",
      hasNext = true,
      submissions = { row("107", 10, "Accepted"), row("108", 10, "Accepted") },
    },
    [8] = { lastKey = vim.NIL, hasNext = true, submissions = { row("108", 10, "Accepted") } },
  }
  local submissions = function(req) return stub.graphql { questionSubmissionList = PAGES[stub.variables(req).offset] } end
  lc.says.submissionList = function(req) return submissions(req) end
  local CODE = "class Solution:\n    def twoSum(self, nums, target):\n        return [0, 0]"
  local function details(fields)
    return vim.tbl_extend("force", {
      runtimeDisplay = "52 ms",
      runtimePercentile = 87.3,
      memoryDisplay = "17.9 MB",
      memoryPercentile = 45.12,
      code = CODE,
      timestamp = now - 7300,
      statusCode = 10,
      lang = { name = "python3", verboseName = "Python3" },
      question = { titleSlug = "two-sum" },
      runtimeError = vim.NIL,
      compileError = vim.NIL,
      lastTestcase = "",
      codeOutput = "",
      expectedOutput = "",
      stdOutput = "",
      totalCorrect = 57,
      totalTestcases = 57,
    }, fields or {})
  end
  local DETAILS = {
    ["101"] = details(),
    ["102"] = details {
      statusCode = 11,
      lastTestcase = "[3,3]\n6",
      codeOutput = "[0,0]",
      expectedOutput = "[0,1]",
      stdOutput = "```\n# " .. EVIL,
      totalCorrect = 38,
    },
    ["103"] = details { statusCode = 15, lang = { name = "cpp", verboseName = "C++" }, code = "int a;" },
    ["104"] = details { question = { titleSlug = "three-sum" } },
    ["105"] = details { code = CODE .. "\n# @leet end" },
    ["106"] = details { statusCode = vim.NIL },
    ["107"] = vim.NIL,
  }
  lc.says.submissionDetails = function(req)
    return stub.graphql { submissionDetails = DETAILS[tostring(stub.variables(req).submissionId)] }
  end
  --- Opens the submission in row `index` of the list.
  local function open_submission(index)
    api.nvim_set_current_win(left_win())
    api.nvim_win_set_cursor(left_win(), { index + 3, 0 })
    press "<CR>"
  end

  local lists_before = count "submissionList"
  config.auth.is_signed_in = false
  api.nvim_set_current_win(q.winid)
  press "<Leader>Lh"
  ok(
    "signed out, <Leader>Lh says to sign in and asks nothing",
    has(left_text(), "Sign in to LeetCode to see your submissions")
      and count "submissionList" == lists_before
      and lit() == "Submissions",
    vim.inspect { left_text(), count "submissionList" }
  )
  config.auth.is_signed_in = true
  press "R"
  wait_for("the submissions", shows "Load more")
  ok(
    "signed in, one request for the first page: the problem, from the first, 20 of them",
    count "submissionList" == lists_before + 1
      and vim.deep_equal(stub.variables(last "submissionList"), { questionSlug = "two-sum", offset = 0, limit = 20 }),
    vim.inspect(stub.variables(last "submissionList"))
  )
  local lines = left_lines()
  ok(
    "the list: a title, a row per submission, and a line that loads more",
    lines[1] == "Submissions"
      and lines[4]:match "^✓ Accepted%s+Python3%s+52 ms%s+17%.9 MB%s+2 hours ago$" ~= nil
      and lines[6]:match "^✗ Runtime Error%s+C%+%+" ~= nil
      and lines[9]:match "^… Pending" ~= nil
      and #lines == 12
      and lines[12] == "Load more (Enter)",
    vim.inspect(lines)
  )
  ok(
    "LeetCode's words for a verdict are in the list's lines only: not in the bar, and no Markdown is read",
    has(lines[5], "%{system('x')}")
      and not has(vim.wo[left_win()].winbar, "system")
      and vim.treesitter.highlighter.active[left_buf()] == nil,
    vim.wo[left_win()].winbar
  )
  ok(
    "a list has the guarded gx too",
    vim.fn.maparg("gx", "n", false, true).buffer == 1 and vim.wo[left_win()].cursorline
  )

  go_to "Load more"
  press "<CR>"
  wait_for("the second page", function() return #left_lines() == 13 end)
  ok(
    "Load more asks for the page after those loaded, with the key of the last answer",
    vim.deep_equal(
      stub.variables(last "submissionList"),
      { questionSlug = "two-sum", offset = 7, limit = 20, lastKey = "key-1" }
    ) and count "submissionList" == lists_before + 2,
    vim.inspect(stub.variables(last "submissionList"))
  )
  ok(
    "a submission that is loaded already is not added twice",
    #left_lines() == 13 and left_lines()[13] == "Load more (Enter)",
    vim.inspect(left_lines())
  )
  go_to "Load more"
  press "<CR>"
  wait_for("the end of the list", shows "LeetCode sent no new rows.")
  ok(
    "a page without a new submission ends the list",
    stub.variables(last "submissionList").offset == 8 and not has(left_text(), "Load more"),
    left_text()
  )

  local before_detail = #lc.requests
  open_submission(2)
  wait_for("the submission", shows "### Code")
  ok(
    "Enter on a submission asks for it by its id, as a number",
    #lc.requests == before_detail + 1
      and vim.deep_equal(stub.variables(last "submissionDetails"), { submissionId = 102 }),
    vim.inspect(stub.variables(last "submissionDetails"))
  )
  text = left_text()
  ok(
    "its page: the verdict, how far it got, the input it failed at by the parameters' names, and its code",
    has(text, "## ✗ Wrong Answer systemx")
      and has(text, "Python3 · 38 / 57 testcases passed")
      and has(text, "### Last executed input\n```\nnums = [3,3]\ntarget = 6\n```")
      and has(text, "### Expected\n```\n[0,1]\n```")
      and has(text, "### Code\n```python\n" .. CODE .. "\n```"),
    text
  )
  ok(
    "what the program printed stands in a fence it cannot close",
    has(text, "### Stdout\n````\n```\n# %{system('x')}"),
    text
  )
  ok(
    "it is Markdown, under Submissions, with its keys",
    vim.treesitter.highlighter.active[left_buf()] ~= nil
      and lit() == "Submissions"
      and has(hint(), "p into the solution · d diff")
      and has(hint(), "<Leader>Lu input as a testcase"),
    hint()
  )
  press "<BS>"
  ok(
    "Backspace is the list again, as it was, without a request",
    left_lines()[1] == "Submissions" and #left_lines() == 13 and #lc.requests == before_detail + 1
  )
  open_submission(2)
  ok(
    "a submission seen before is not asked for again",
    has(left_text(), "### Code") and #lc.requests == before_detail + 1
  )

  vim.fn.setreg('"', "")
  press "c"
  ok("c copies its code", vim.fn.getreg '"' == CODE)
  press "o"
  ok(
    "o opens its page on the website",
    opened[#opened] == "https://leetcode.com/submissions/detail/102/",
    opened[#opened]
  )
  local cases_before =
    #vim.tbl_filter(function(buf) return vim.bo[buf].filetype == panel.FILETYPE end, api.nvim_list_bufs())
  press "<Leader>Lu"
  local panel_lines = api.nvim_buf_get_lines(api.nvim_win_get_buf(panel.window(tab)), 0, -1, false)
  ok(
    "<Leader>Lu in it makes the input it failed at a testcase",
    vim.deep_equal(panel_lines, { "[3,3]", "6" })
      and #vim.tbl_filter(function(buf) return vim.bo[buf].filetype == panel.FILETYPE end, api.nvim_list_bufs())
        == cases_before + 1,
    vim.inspect(panel_lines)
  )

  local solution_before = api.nvim_buf_get_lines(q.bufnr, 0, -1, false)
  local function solution_lines() return api.nvim_buf_get_lines(q.bufnr, 0, -1, false) end
  told = #notes
  answering("No", function() press "p" end)
  ok(
    "p asks first, and No changes nothing",
    asked[#asked].prompt == "Replace the solution's code with this submission's?"
      and vim.deep_equal(asked[#asked].items, { "No", "Yes" })
      and vim.deep_equal(solution_lines(), solution_before)
  )
  answering("Yes", function() press "p" end)
  ok(
    "Yes makes the submission's code the solution's, between its markers, and goes there",
    vim.deep_equal(plugin.code_section(tab).code, vim.split(CODE, "\n"))
      and api.nvim_get_current_win() == q.winid
      and has(told_since(told), "loaded submission 102 into the solution: u undoes it."),
    vim.inspect { solution_lines(), told_since(told) }
  )
  vim.cmd "silent undo"
  ok(
    "one u takes it back, to the letter",
    vim.deep_equal(solution_lines(), solution_before),
    vim.inspect(solution_lines())
  )

  local DIFF_OPTIONS = { "diff", "wrap", "scrollbind", "cursorbind", "foldmethod", "foldcolumn", "foldenable" }
  local solution_options = window_options(q.winid, DIFF_OPTIONS)
  api.nvim_set_current_win(left_win())
  local submission_buf = left_buf()
  press "d"
  local copy = left_buf()
  local expected_copy = plugin.solution_with(tab, vim.split(CODE, "\n"))
  ok(
    "d shows the solution with the submission's code in its place, both windows in diff mode",
    copy ~= submission_buf
      and vim.deep_equal(left_lines(), expected_copy)
      and vim.wo[left_win()].diff
      and vim.wo[q.winid].diff
      and not vim.bo[copy].modifiable,
    vim.inspect { left_lines(), vim.wo[left_win()].diff, vim.wo[q.winid].diff }
  )
  ok(
    "the bar says so in fixed words, and the copy is coloured as the solution's language",
    bar_text() == " Diff  submission 102 | your code · q leaves "
      and (vim.treesitter.highlighter.active[copy] ~= nil) == pcall(vim.treesitter.language.inspect, "python"),
    bar_text()
  )
  press "q"
  ok(
    "q leaves the diff: the submission again, both windows as they were",
    has(left_text(), "### Code")
      and not vim.wo[left_win()].diff
      and vim.deep_equal(window_options(q.winid, DIFF_OPTIONS), solution_options)
      and vim.wo[left_win()].wrap,
    vim.inspect { window_options(q.winid, DIFF_OPTIONS), solution_options }
  )
  press "d"
  press "<Leader>Lh"
  ok(
    "another view ends the diff too",
    left_lines()[1] == "Submissions"
      and not vim.wo[left_win()].diff
      and vim.deep_equal(window_options(q.winid, DIFF_OPTIONS), solution_options)
  )
  open_submission(2)
  press "d"
  api.nvim_exec_autocmds("BufWinLeave", { buffer = q.bufnr })
  settle()
  ok(
    "and so does the solution leaving its window (another language of the problem): the description is back",
    left_buf() == description_buf and not vim.wo[left_win()].diff and not vim.wo[q.winid].diff
  )
  press "<Leader>Lh"
  open_submission(2)
  press "d"
  api.nvim_set_current_win(q.winid)
  vim.cmd "Leet desc"
  settle()
  ok(
    "and the left window closing",
    plugin.description_window(tab) == nil
      and vim.deep_equal(window_options(q.winid, DIFF_OPTIONS), solution_options)
      and #reader_bufs() == 0,
    vim.inspect(window_options(q.winid, DIFF_OPTIONS))
  )

  press "<Leader>Lh"
  --- What is said when `key` is pressed in the submission of row `index`, and whether nothing was asked and
  --- the solution is as it was.
  local function refusal(index, key)
    open_submission(index)
    wait_for("the submission", shows "### Code")
    local mark, questions_before = #notes, #asked
    answering("Yes", function() press(key) end)
    local said = told_since(mark)
    local untouched = #asked == questions_before and vim.deep_equal(solution_lines(), solution_before)
    press "<BS>"
    return said, untouched
  end
  local said, untouched = refusal(3, "p")
  ok(
    "a submission in another language is not loaded, and no question is asked",
    untouched
      and said
        == "LeetCode: this submission is in C++ and the solution in Python3: switch with <Leader>Ll, then try again.",
    said
  )
  said, untouched = refusal(3, "d")
  ok("nor diffed", untouched and has(said, "this submission is in C++") and not vim.wo[q.winid].diff, said)
  said, untouched = refusal(4, "p")
  ok("nor one of another problem", untouched and said == "LeetCode: this submission is of another problem.", said)
  said, untouched = refusal(5, "p")
  ok(
    "nor code with a line that would end the solution's code early",
    untouched and said == "LeetCode: " .. plugin.CODE_HAS_MARKER,
    said
  )

  local before_pending = count "submissionDetails"
  open_submission(6)
  wait_for("the pending submission", shows "still judging")
  press "<BS>"
  open_submission(6)
  wait_for("the pending submission", shows "still judging")
  ok("a submission LeetCode still judges is asked for again each time", count "submissionDetails" == before_pending + 2)
  press "<BS>"
  open_submission(7)
  wait_for("the missing details", shows "LeetCode sent no details: the session may have expired.")
  press "<BS>"

  lc.says.submissionDetails = "held"
  open_submission(1)
  ok("while a submission is awaited the view says so", has(left_text(), "Loading the submission..."))
  press "<BS>"
  lc.release(stub.graphql { submissionDetails = DETAILS["101"] })
  settle()
  ok("its answer does not take the list's place", left_lines()[1] == "Submissions")
  local before_cached = #lc.requests
  open_submission(1)
  ok(
    "and is there when the submission is opened again: an accepted one with what it beats",
    #lc.requests == before_cached
      and has(left_text(), "## ✓ Accepted")
      and has(left_text(), "**Runtime** `52 ms` · beats 87.3%"),
    left_text()
  )
  told = #notes
  press "<Leader>Lu"
  ok(
    "an accepted submission has no failing input to use",
    told_since(told) == "LeetCode: this submission has no failing input.",
    told_since(told)
  )
  press "<BS>"

  local before_reload = count "submissionList"
  submissions = function() return "held" end
  api.nvim_win_set_cursor(left_win(), { 6, 0 })
  press "R"
  press "R"
  ok(
    "R asks for the first page again, once while it is awaited",
    count "submissionList" == before_reload + 1 and has(left_text(), "Loading your submissions")
  )
  lc.release(stub.graphql { questionSubmissionList = PAGES[0] })
  wait_for("the list", shows "Load more")
  ok(
    "and keeps the cursor on its submission",
    api.nvim_win_get_cursor(left_win())[1] == 6,
    api.nvim_win_get_cursor(left_win())[1]
  )
  submissions = function() return stub.graphql { questionSubmissionList = vim.NIL } end
  press "R"
  wait_for("the expired session", shows "it may have expired")
  submissions = function() return stub.graphql { questionSubmissionList = { submissions = {} } } end
  press "R"
  wait_for("the empty list", shows "No submissions of this problem yet.")
  press "o"
  ok(
    "o in the list opens the problem's Submissions page",
    opened[#opened] == "https://leetcode.com/problems/two-sum/submissions/",
    opened[#opened]
  )
  press "q"

  ----------------------------------------------------------------------------------------- the solutions
  local function node(id, fields)
    return {
      node = vim.tbl_extend("force", {
        topicId = id,
        title = "Solution " .. id,
        slug = "solution-" .. id,
        hitCount = 2400000,
        createdAt = "2023-08-01T10:00:00+00:00",
        reactions = { { count = 1234, reactionType = "UPVOTE" } },
        tags = { { slug = "python3" } },
        author = { userName = "someone" },
      }, fields or {}),
    }
  end
  local first_page = { node(201, { title = "Hash map " .. EVIL, author = { userName = EVIL } }) }
  for id = 202, 215 do
    first_page[#first_page + 1] = node(id)
  end
  lc.says.communitySolutions = function(req)
    local skip = stub.variables(req).skip
    local edges = skip == 0 and first_page or { node(215), node(216, { slug = "a/../b" }) }
    return stub.graphql { ugcArticleSolutionArticles = { totalNum = 40, edges = edges } }
  end
  local BODY = [[# Intuition\nUse a map, ]] .. MARK .. [[.\n\n```C++ []\nint b;\n```\n```Python3 []\nb = 1\n```\nDone.]]
  local solution = {
    title = "Hash map " .. EVIL,
    content = BODY,
    author = { userName = EVIL },
    createdAt = "2023-08-01T10:00:00+00:00",
  }
  lc.says.communitySolution = function() return stub.graphql { ugcArticleSolutionArticle = solution } end

  api.nvim_set_current_win(q.winid)
  press "<Leader>Lw"
  wait_for("the solutions", shows "Load more")
  ok(
    "<Leader>Lw asks for the most voted solutions in the solution's language, 15 of them",
    count "communitySolutions" == 1
      and vim.deep_equal(
        stub.variables(last "communitySolutions"),
        { questionSlug = "two-sum", skip = 0, first = 15, tagSlugs = { "python3" } }
      )
      and has(last("communitySolutions").body, "MOST_VOTES"),
    vim.inspect(stub.variables(last "communitySolutions"))
  )
  lines = left_lines()
  ok(
    "the list: what is shown, a row per solution, and a line that loads more",
    lines[1] == "Solutions · Most votes · Python3 only"
      and has(lines[4], "▲ 1.2K   Hash map %{system('x')}")
      and has(lines[5], "Solution 202   someone · 2.4M views · 2023-08-01 · python3")
      and #lines == 20
      and lines[20] == "Load more (Enter)"
      and lit() == "Solutions",
    vim.inspect(lines)
  )
  press "s"
  wait_for("the most recent", shows "Most recent")
  ok(
    "s asks for the most recent instead",
    count "communitySolutions" == 2
      and has(last("communitySolutions").body, "MOST_RECENT")
      and left_lines()[1] == "Solutions · Most recent · Python3 only"
  )
  press "a"
  wait_for("all languages", shows "all languages")
  ok(
    "a for those in every language",
    count "communitySolutions" == 3
      and vim.json.encode(stub.variables(last "communitySolutions").tagSlugs) == "[]"
      and has(last("communitySolutions").body, "MOST_RECENT"),
    last("communitySolutions").body
  )
  go_to "Load more"
  press "<CR>"
  wait_for("the second page", shows "Solution 216")
  ok(
    "Load more asks for those after the ones loaded; a page that is not full is the last",
    stub.variables(last "communitySolutions").skip == 15 and #left_lines() == 19 and not has(left_text(), "Load more"),
    vim.inspect(left_lines())
  )

  local before_solution = #lc.requests
  api.nvim_win_set_cursor(left_win(), { 4, 0 })
  press "<CR>"
  wait_for("the solution", shows "Use a map")
  text = left_text()
  ok(
    "Enter on a solution asks for it by its id",
    #lc.requests == before_solution + 1
      and vim.deep_equal(stub.variables(last "communitySolution"), { topicId = "201" }),
    vim.inspect(stub.variables(last "communitySolution"))
  )
  ok(
    "its article: the title, who wrote it in plain letters, the body read from its one line of escapes",
    has(text, "# Hash map %{system('x')}")
      and has(text, "\nsystemx " .. MARK .. " a · ▲ 1234 · 2023-08-01\n")
      and has(text, "# Intuition\nUse a map, "),
    text
  )
  ok(
    "its code in the language picked before, in the editorial",
    has(text, "```cpp\nint b;\n```") and not has(text, "b = 1"),
    text
  )
  press "o"
  ok(
    "o opens its page on the website",
    opened[#opened] == "https://leetcode.com/problems/two-sum/solutions/201/solution-201/",
    opened[#opened]
  )
  press "<BS>"
  api.nvim_win_set_cursor(left_win(), { 4, 0 })
  press "<CR>"
  ok(
    "Backspace is the list; a solution seen before is not asked for again",
    has(left_text(), "Use a map") and #lc.requests == before_solution + 1
  )
  press "<BS>"
  solution = vim.NIL
  go_to "Solution 216"
  press "<CR>"
  wait_for("the deleted solution", shows "it may have been deleted")
  press "o"
  ok(
    "a solution LeetCode names in a form that makes no address opens the Solutions page",
    opened[#opened] == "https://leetcode.com/problems/two-sum/solutions/",
    opened[#opened]
  )
  ok(
    "the addresses of pages take only ids of digits and names of letters, digits and dashes",
    pages.submission_url "12a" == nil
      and pages.solution_url("https://leetcode.com/problems/two-sum/", "201", "a/../b") == nil
      and pages.solution_url("https://evil.example/problems/two-sum/", "201", "x") == nil
      and pages.solution_url("https://leetcode.com/problems/two-sum/", "2x", "x") == nil
  )

  ------------------------------------------------------------------------------------------------ leaving
  ok("(a view is shown as LeetCode is left)", #reader_bufs() == 1)
  local operations_before = 0
  for _, operation in ipairs(queries.OPERATIONS) do
    operations_before = operations_before + count(operation)
  end
  vim.v.errmsg = ""
  vim.cmd "Leet exit"
  wait_for("LeetCode to close", function() return plugin.menu_buffer() == nil and #questions() == 0 end)
  vim.wait(100)
  ok(
    ":Leet exit leaves no tab, window or buffer of a view",
    #reader_bufs() == 0 and #api.nvim_list_tabpages() == 1 and vim.v.errmsg == "",
    vim.inspect { reader_bufs(), #api.nvim_list_tabpages(), vim.v.errmsg }
  )
  local operations_after = 0
  for _, operation in ipairs(queries.OPERATIONS) do
    operations_after = operations_after + count(operation)
  end
  ok("and asks LeetCode nothing", operations_after == operations_before)

  vim.cmd "Leet"
  wait_for("the sign-in", plugin.signed_in)
  q = open_problem()
  tab = api.nvim_get_current_tabpage()
  editorial = { canSee = true, title = "Two Sum", content = "Short." }
  lc.says.officialSolution = function() return stub.graphql { ugcArticleOfficialSolutionArticle = editorial } end
  local before_again = count "officialSolution"
  press "<Leader>Le"
  wait_for("the editorial", shows "Short.")
  ok(
    "what was loaded is forgotten with it: the editorial is asked for again",
    count "officialSolution" == before_again + 1
  )
  vim.cmd "Leet exit"
  wait_for("LeetCode to close", function() return plugin.menu_buffer() == nil and #questions() == 0 end)
  vim.wait(100)

  ---------------------------------------------------------------------------------------------------- end
  local texts = vim.tbl_map(function(note) return note.msg end, notes)
  texts[#texts + 1] = stub.messages()
  ok("no notification or message holds a secret or LeetCode's text", not leaked(texts), leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

harness.finish(run, err)
