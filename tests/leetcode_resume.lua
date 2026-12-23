-- The last LeetCode session inside the whole configuration (lua/user/leetcode/last_session.lua) and what it uses of
-- lua/user/leetcode/plugin.lua: the problem-list cache, open_problem, the close-all hook and the menu's buttons.
--   bash tests/run.sh leetcode_resume
-- Run it after changing those files, and before keeping an update of leetcode.nvim in lazy-lock.json: plugin.lua
-- uses parts of the plugin that are not its API.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
-- (this test writes leetcode.nvim's files and the last session in Neovim's cache, data and state directories)
stub.refuse_outside_run_sh "leetcode_resume"
local has = stub.has
local api = vim.api
local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
--- The notifications since `mark` (a count of them).
local function since(mark) return vim.list_slice(notes, mark + 1) end
--- Whether one of `list` holds `piece`, at `level` when given.
local function told(list, piece, level)
  return vim.iter(list):any(function(note) return has(note.msg, piece) and (level == nil or note.level == level) end)
end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end
local function mode_of(path)
  local stat = vim.uv.fs_stat(path)
  return stat and ("%o"):format(stat.mode % 512)
end

local lc = stub.install()
lc.says.question = "by_slug"
local TWO = stub.QUESTION
local ADD = stub.question_like {
  id = "2",
  frontend_id = "2",
  title = "Add Two Numbers",
  title_slug = "add-two-numbers",
  difficulty = "Medium",
}
local LONGEST = stub.question_like {
  id = "3",
  frontend_id = "3",
  title = "Longest Substring Without Repeating Characters",
  title_slug = "longest-substring-without-repeating-characters",
}
local MEDIAN = stub.question_like {
  id = "4",
  frontend_id = "4",
  title = "Median of Two Sorted Arrays",
  title_slug = "median-of-two-sorted-arrays",
  is_paid_only = true,
}
local BROKEN = stub.BROKEN_DESCRIPTION
-- (in the problem list, but LeetCode knows no such problem: it answers a null question)
local GHOST = stub.question_like { id = "5", frontend_id = "5", title = "Ghost", title_slug = "ghost-problem" }
for _, question in ipairs { ADD, LONGEST, MEDIAN, BROKEN } do
  lc.questions[question.title_slug] = vim.deepcopy(question)
end
-- Listed under slugs of the usual form, but LeetCode's answer for each names it otherwise: a slug that would run an
-- Ex command in leetcode.nvim's `$tabe <path>`, an id that would put the solution file outside its directory.
local EVIL_SLUG = stub.question_like {
  id = "9",
  frontend_id = "9",
  title = "a slug that runs a command",
  title_slug = "evil-slug",
}
local EVIL_ID = stub.question_like {
  id = "10",
  frontend_id = "10",
  title = "an id that leaves the directory",
  title_slug = "evil-id",
}
lc.questions[EVIL_SLUG.title_slug] =
  vim.tbl_extend("force", vim.deepcopy(EVIL_SLUG), { title_slug = "evil|let g:leetcode_injected = 1|" })
lc.questions[EVIL_ID.title_slug] = vim.tbl_extend("force", vim.deepcopy(EVIL_ID), { frontend_id = "../escaped" })

local run, err = xpcall(function()
  local plugin = require "user.leetcode.plugin"
  local last_session = require "user.leetcode.last_session"
  local file = last_session.file
  local dir = vim.fs.dirname(file)
  ok(
    "the record is stdpath('state')/leetcode/last_session.json",
    file == vim.fn.stdpath "state" .. "/leetcode/last_session.json",
    file
  )
  ok("requiring last_session loads no leetcode.nvim", not plugin.loaded())
  local function write_record(record)
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ type(record) == "string" and record or vim.json.encode(record) }, file)
  end
  local function record_text() return vim.fn.filereadable(file) == 1 and table.concat(vim.fn.readfile(file), "\n") end
  local function problems_of(record)
    return table.concat(vim.tbl_map(function(p) return p.slug .. ":" .. p.lang end, record.problems), " ")
  end
  write_record { version = 1, problems = { { slug = "two-sum", lang = "python3" } }, current = "two-sum" }
  local first_record = record_text()

  ------------------------------------------------------------------------------------------------ :Leet
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile(
    { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(stub.secret "csrf-resume", stub.secret "sess-resume") },
    cookie_file
  )
  local tabs_before, started_in = #api.nvim_list_tabpages(), vim.fn.getcwd(-1, -1)
  vim.cmd "Leet"
  ok("leetcode.nvim runs non-standalone: :Leet opened a tab page", #api.nvim_list_tabpages() == tabs_before + 1)
  local function menu() return _G._Lc_state.menu end
  local function lines() return api.nvim_buf_get_lines(menu().bufnr, 0, -1, false) end
  local function line_of(text)
    for i, line in ipairs(lines()) do
      if has(line, text) then return i, line end
    end
  end
  wait_for("the menu", function() return plugin.signed_in() and line_of "Last Session" ~= nil end)
  ok(
    ":Leet asks LeetCode for no problem, though there is a record",
    #lc.of "question" == 0 and record_text() == first_record,
    vim.inspect(lc.of "question")
  )
  local config = require "leetcode.config"
  local home = config.storage.home:absolute()
  stub.write_problem_list {
    stub.problem_entry("todo", TWO),
    stub.problem_entry("ac", ADD),
    stub.problem_entry("notac", LONGEST),
    stub.problem_entry("todo", MEDIAN),
    stub.problem_entry("todo", BROKEN),
    stub.problem_entry("todo", GHOST),
    stub.problem_entry("todo", EVIL_SLUG),
    stub.problem_entry("todo", EVIL_ID),
  }

  ------------------------------------------------------------------------------------------------- menu
  local problems_at, last_at, stats_at = line_of "Problems", line_of "Last Session", line_of "Statistics"
  ok(
    "the menu shows Last Session second, between Problems and Statistics",
    problems_at and last_at and stats_at and problems_at < last_at and last_at < stats_at,
    table.concat(lines(), "\n")
  )
  -- selene: allow(bad_string_escape)
  ok("with its icon", has(select(2, line_of "Last Session"), "\u{F02DA}"), select(2, line_of "Last Session"))
  local function buttons(page)
    local module = require("leetcode-ui.group.page." .. page)
    local list = vim.tbl_filter(
      function(item) return type(item) == "table" and item.class and item.class.name == "LeetMenuButtons" end,
      module._.items
    )[1]
    return list._.items
  end
  local menu_buttons = buttons "menu"
  ok(
    "the button is second on the menu page, on l, and presses resume",
    menu_buttons[2]._.opts.sc == "l" and menu_buttons[2]._.opts.on_press == last_session.resume,
    vim.inspect(menu_buttons[2]._.opts)
  )
  ok("the sign-in page's first button is still the browser's, on b", buttons("signin")[1]._.opts.sc == "b")
  local requests = #lc.requests
  menu():draw()
  ok("drawing the menu asks LeetCode nothing", #lc.requests == requests)
  local count_before = #menu_buttons
  plugin.add_button("menu", 2, { text = "Last Session", icon = "x", key = "l", on_press = function() end })
  ok("add_button again for the same page and key adds nothing", #buttons "menu" == count_before)
  ok(
    "add_button refuses a key in use on that page",
    not pcall(plugin.add_button, "menu", 1, { text = "x", icon = "x", key = "p", on_press = function() end })
  )
  ok(
    "add_button refuses a place outside the list",
    not pcall(
      plugin.add_button,
      "menu",
      count_before + 2,
      { text = "x", icon = "x", key = "~", on_press = function() end }
    )
  )

  ------------------------------------------------------------------------------------------------- read
  local function read_case(name, content, expect_reason)
    vim.fn.delete(file, "rf")
    if content then write_record(content) end
    local record, reason = last_session.read()
    ok(("read(), %s"):format(name), record == nil and reason == expect_reason, vim.inspect { record, reason })
  end
  read_case("no file: no record, no reason", nil, nil)
  read_case("not JSON", "{", file .. " is not JSON: delete it to start afresh")
  -- selene: allow(bad_string_escape)
  local BIDI, E_ACUTE = "\u{202E}", "\u{E9}" -- right-to-left override, é
  local other_version = file .. " has another version, which this configuration does not read"
  read_case("version 2", { version = 2, problems = {} }, other_version)
  -- (the file's value is not quoted)
  read_case("version with a bidi control", { version = BIDI .. "1", problems = {} }, other_version)
  local function damaged(what) return ("%s is damaged (%s): delete it to start afresh"):format(file, what) end
  read_case("no version", { problems = {} }, damaged "no version")
  read_case("a list", "[1, 2]", damaged "no JSON object")
  read_case("problems no list", { version = 1, problems = { a = 1 } }, damaged "problems is no list")
  read_case("no problems", { version = 1 }, damaged "problems is no list")
  local function bad_problem(i) return damaged(("problem %d lacks a slug or language of the expected form"):format(i)) end
  read_case("a problem without lang", { version = 1, problems = { { slug = "x" } } }, bad_problem(1))
  read_case(
    "a problem with an empty slug",
    { version = 1, problems = { { slug = "x", lang = "cpp" }, { slug = "", lang = "cpp" } } },
    bad_problem(2)
  )
  -- S5: what a slug and a language look like, as they go into messages and the view's rows
  for _, hostile in ipairs {
    { "a slug with a colon", { slug = "a:b", lang = "c" } },
    { "a language with a colon", { slug = "a", lang = "b:c" } },
    { "a slug with a bar", { slug = "a|!touch x", lang = "cpp" } },
    { "a slug with a control character", { slug = "a\27[2J", lang = "cpp" } },
    { "a slug with a bidi control", { slug = "a" .. BIDI .. "b", lang = "cpp" } },
    { "a slug with a non-ASCII letter", { slug = "caf" .. E_ACUTE, lang = "cpp" } },
    { "a slug of 101 bytes", { slug = ("a"):rep(101), lang = "cpp" } },
    { "a language of 33 bytes", { slug = "a", lang = ("c"):rep(33) } },
    { "a language with a space", { slug = "a", lang = "c pp" } },
  } do
    local name, problem = unpack(hostile)
    read_case(name, { version = 1, problems = { { slug = "x", lang = "cpp" }, problem } }, bad_problem(2))
  end
  read_case("current a number", { version = 1, problems = {}, current = 5 }, damaged "current is no slug")
  read_case("current null", '{"version":1,"problems":[],"current":null}', damaged "current is no slug")
  read_case(
    "current with a bidi control",
    { version = 1, problems = {}, current = "a" .. BIDI },
    damaged "current is no slug"
  )
  -- S4: no more than MAX_PROBLEMS problems, each once
  local too_many = {}
  for i = 1, last_session.MAX_PROBLEMS + 1 do
    too_many[i] = { slug = "problem-" .. i, lang = "python3" }
  end
  read_case(
    ("%d problems"):format(#too_many),
    { version = 1, problems = too_many },
    damaged(("more than %d problems"):format(last_session.MAX_PROBLEMS))
  )
  write_record { version = 1, problems = vim.list_slice(too_many, 1, last_session.MAX_PROBLEMS) }
  ok(
    ("read(), %d problems: a record"):format(last_session.MAX_PROBLEMS),
    #((last_session.read() or {}).problems or {}) == last_session.MAX_PROBLEMS
  )
  write_record {
    version = 1,
    problems = { { slug = "a", lang = "cpp" }, { slug = "b", lang = "cpp" }, { slug = "a", lang = "python3" } },
  }
  local record, reason = last_session.read()
  ok(
    "read(), a slug twice: only the first",
    record and problems_of(record) == "a:cpp b:cpp",
    vim.inspect { record, reason }
  )
  -- S3: no file but a regular one, of at most MAX_BYTES, and nothing that blocks
  vim.fn.delete(file, "rf")
  vim.fn.mkdir(file, "p")
  record, reason = last_session.read()
  ok(
    "read(), a directory in its place: the file and why",
    record == nil and reason == file .. ": not a regular file",
    reason
  )
  vim.fn.delete(file, "d")
  --- read()'s answer for a FIFO at the record's place (or a symlink to one), and how long it took in ms.
  local function read_fifo(through_link)
    local fifo = through_link and (dir .. "/fifo") or file
    vim.fn.delete(file, "rf")
    assert(vim.system({ "mkfifo", fifo }):wait().code == 0, "mkfifo failed")
    if through_link then assert(vim.uv.fs_symlink(fifo, file)) end
    local started = vim.uv.hrtime()
    local fifo_record, fifo_reason = last_session.read()
    local ms = (vim.uv.hrtime() - started) / 1e6
    vim.fn.delete(file)
    vim.fn.delete(fifo)
    return fifo_record, fifo_reason, ms
  end
  for _, through_link in ipairs { false, true } do
    local fifo_record, fifo_reason, ms = read_fifo(through_link)
    ok(
      ("read(), a FIFO%s: refused at once, the file and why"):format(through_link and " through a symlink" or ""),
      fifo_record == nil and fifo_reason == file .. ": not a regular file" and ms < 1000,
      vim.inspect { fifo_reason, ms }
    )
  end
  vim.fn.writefile({ ("x"):rep(last_session.MAX_BYTES) }, file)
  record, reason = last_session.read()
  ok(
    "read(), a file larger than MAX_BYTES: the file and why",
    record == nil and reason == ("%s: larger than %d bytes"):format(file, last_session.MAX_BYTES),
    reason
  )
  write_record { version = 1, problems = {} }
  vim.fn.setfperm(file, "---------")
  record, reason = last_session.read()
  ok(
    "read(), a file it may not read: the file and the error",
    record == nil and has(reason, file) and has(reason, "EACCES"),
    reason
  )
  vim.fn.setfperm(file, "rw-------")
  write_record {
    version = 1,
    problems = { { slug = "two-sum", lang = "cpp", extra = 1 } },
    current = "two-sum",
    more = 2,
  }
  record, reason = last_session.read()
  ok(
    "read(), a record: its problems and current",
    reason == nil
      and vim.deep_equal(
        record,
        { version = 1, problems = { { slug = "two-sum", lang = "cpp" } }, current = "two-sum" }
      ),
    vim.inspect { record, reason }
  )
  write_record '{"version":1,"problems":[{"slug":"two-sum","lang":"cpp"}]}'
  record = last_session.read()
  ok("read(), a record without current", record and record.current == nil, vim.inspect(record))

  ----------------------------------------------------------------------------------------- open_problem
  local REASONS = plugin.REASONS
  local function questions() return _G._Lc_state.questions end
  local function open_list()
    return table.concat(vim.tbl_map(function(p) return p.slug .. ":" .. p.lang end, plugin.open_problems()), " ")
  end
  local function close_all()
    for _, q in ipairs(vim.list_slice(questions())) do
      q:unmount()
    end
    wait_for("the problems to close", function() return #questions() == 0 end)
    vim.wait(20)
  end
  --- open_problem(slug, lang), and the question requests it made.
  local function open(slug, lang)
    local before = #lc.of "question"
    local outcome, why = plugin.open_problem(slug, lang)
    return outcome, why, vim.list_slice(lc.of "question", before + 1)
  end
  local function slugs_asked(reqs) return table.concat(vim.tbl_map(stub.slug_asked, reqs), " ") end

  -- refusals, before any request
  config.auth.is_signed_in = false
  local outcome, why, asked = open("two-sum", "python3")
  config.auth.is_signed_in = true
  ok(
    "open_problem signed out: refused, nothing asked",
    outcome == "refused" and why == REASONS.signed_out and #asked == 0,
    vim.inspect { outcome, why }
  )
  outcome, why, asked = open("no-such-problem", "python3")
  ok(
    "not in the problem list: refused, nothing asked",
    outcome == "refused" and why == REASONS.not_listed and #asked == 0,
    vim.inspect { outcome, why }
  )
  outcome, why, asked = open(MEDIAN.title_slug, "python3")
  ok(
    "Premium only: refused, nothing asked",
    outcome == "refused" and why == REASONS.premium and #asked == 0,
    vim.inspect { outcome, why }
  )
  outcome, why, asked = open("two-sum", "cobol")
  ok(
    "an unknown language: refused, naming it, nothing asked",
    outcome == "refused" and why == "unknown language cobol" and #asked == 0,
    vim.inspect { outcome, why }
  )
  local list_file = config.storage.cache:joinpath("problemlist").filename
  local list_text = table.concat(vim.fn.readfile(list_file), "\n")
  assert(vim.uv.fs_rename(list_file, list_file .. ".away"))
  local list, list_reason = plugin.problem_list()
  ok(
    "problem_list() without its file: nil, no reason",
    list == nil and list_reason == nil,
    vim.inspect { list, list_reason }
  )
  outcome, why, asked = open("two-sum", "python3")
  ok(
    "without the problem-list file: refused, nothing asked",
    outcome == "refused" and why == REASONS.not_listed and #asked == 0,
    vim.inspect { outcome, why }
  )
  assert(vim.uv.fs_rename(list_file .. ".away", list_file))
  vim.fn.writefile({ list_text:sub(1, 100) }, list_file)
  outcome, why, asked = open("two-sum", "python3")
  ok(
    "half a problem-list file: refused, naming the file, nothing asked",
    outcome == "refused" and has(why, "could not be read (" .. list_file .. " is not JSON)") and #asked == 0,
    vim.inspect { outcome, why }
  )
  vim.fn.writefile({ vim.json.encode { version = config.version, data = { ["two-sum"] = {} } } }, list_file)
  local raised, raise_err = pcall(plugin.open_problem, "two-sum", "python3")
  ok(
    "a problem-list cache of another shape is a change of leetcode.nvim",
    not raised and has(raise_err, "leetcode.nvim changed: its problem-list cache"),
    raise_err
  )
  -- R7: a cache of another version is merely old (the plugin fetches the list again), whatever its shape
  vim.fn.writefile({ vim.json.encode { version = "0.0", data = { ["two-sum"] = {} } } }, list_file)
  raised, list, list_reason = pcall(plugin.problem_list)
  ok(
    "problem_list(), a cache of another version: the file and why, nothing raised",
    raised and list == nil and list_reason == list_file .. " was written by another version of leetcode.nvim",
    vim.inspect { raised, list, list_reason }
  )
  outcome, why, asked = open("two-sum", "python3")
  ok(
    "and open_problem refuses, naming it, nothing asked",
    outcome == "refused" and has(why, "another version of leetcode.nvim") and #asked == 0,
    vim.inspect { outcome, why }
  )
  -- S3: no file but a regular one, of at most PROBLEM_LIST_MAX_BYTES, and nothing that blocks
  vim.fn.delete(list_file)
  assert(vim.system({ "mkfifo", list_file }):wait().code == 0, "mkfifo failed")
  local started = vim.uv.hrtime()
  list, list_reason = plugin.problem_list()
  local ms = (vim.uv.hrtime() - started) / 1e6
  vim.fn.delete(list_file)
  ok(
    "problem_list(), a FIFO: refused at once, the file and why",
    list == nil and list_reason == list_file .. ": not a regular file" and ms < 1000,
    vim.inspect { list_reason, ms }
  )
  -- (a sparse file: nothing of that size is written)
  local big = assert(vim.uv.fs_open(list_file, "w", 384))
  assert(vim.uv.fs_ftruncate(big, plugin.PROBLEM_LIST_MAX_BYTES + 1))
  vim.uv.fs_close(big)
  list, list_reason = plugin.problem_list()
  ok(
    "problem_list(), a file larger than PROBLEM_LIST_MAX_BYTES: the file and why",
    list == nil and list_reason == ("%s: larger than %d bytes"):format(list_file, plugin.PROBLEM_LIST_MAX_BYTES),
    list_reason
  )
  vim.fn.writefile({ list_text }, list_file)
  ok("the problem list is back", (plugin.problem_list() or { by_slug = {} }).by_slug["two-sum"] ~= nil)

  -- opened, in a language that is not leetcode.nvim's default
  ok("leetcode.nvim's default language is python3", config.lang == "python3", config.lang)
  local menu_win = menu().winid
  outcome, why, asked = open("two-sum", "cpp")
  local q = questions()[1]
  ok("two-sum in C++: opened", outcome == "opened" and why == nil, vim.inspect { outcome, why })
  ok("after one request for it", slugs_asked(asked) == "two-sum", slugs_asked(asked))
  ok(
    "as a real problem, in C++ (else leetcode.nvim changed: q.lang before mount)",
    #questions() == 1
      and q.lang == "cpp"
      and api.nvim_buf_get_name(q.bufnr) == home .. "/1.two-sum.cpp"
      and q.description
      and api.nvim_buf_is_valid(q.description.bufnr),
    vim.inspect { #questions(), q and q.lang, q and api.nvim_buf_get_name(q.bufnr) }
  )
  ok(
    "its solution window is current, in a problem tab",
    api.nvim_get_current_win() == q.winid and plugin.tab_kind(0) == "problem"
  )
  api.nvim_set_current_win(menu_win)
  local tab_count = #api.nvim_list_tabpages()
  outcome, why, asked = open("two-sum", "python3")
  ok(
    "open already (in C++): opened, gone to, nothing asked",
    outcome == "opened"
      and #asked == 0
      and api.nvim_get_current_win() == q.winid
      and #api.nvim_list_tabpages() == tab_count,
    vim.inspect { outcome, why, #asked }
  )

  -- failures
  local function solution_names(slug)
    local found = {}
    for name in vim.fs.dir(home) do
      local parsed = plugin.parse_solution_name(name)
      if parsed and parsed.slug == slug then found[#found + 1] = name end
    end
    return table.concat(found, " ")
  end
  --- open_problem(slug, lang) answered `says`, from the menu: its outcome and reason, and whether it left the
  --- tabs, the current window and the solution files of `slug` as they were.
  local function failing(slug, lang, says)
    api.nvim_set_current_win(menu_win)
    lc.says.question = says
    local tabs, files = #api.nvim_list_tabpages(), solution_names(slug)
    local result = { open(slug, lang) }
    lc.says.question = "by_slug"
    local same = #api.nvim_list_tabpages() == tabs
      and api.nvim_get_current_win() == menu_win
      and solution_names(slug) == files
    return result[1], result[2], same
  end
  local same
  outcome, why, same = failing(ADD.title_slug, "python3", "raise")
  ok(
    "a request that raises, quoting the Cookie header: failed, a fixed reason, nothing left",
    outcome == "failed" and why == REASONS.request and same,
    vim.inspect { outcome, why, same, solution_names(ADD.title_slug) }
  )
  outcome, why, same = failing(ADD.title_slug, "python3", "403")
  ok(
    "a refused request: failed, nothing left",
    outcome == "failed" and why == REASONS.request and same,
    vim.inspect { outcome, why, same }
  )
  outcome, why, same = failing(GHOST.title_slug, "python3", "by_slug")
  ok(
    "a problem LeetCode does not know (leetcode.nvim raises): failed, a fixed reason, nothing left",
    outcome == "failed" and why == REASONS.raised and same,
    vim.inspect { outcome, why, same }
  )
  local made_tabs = 0
  local counting = api.nvim_create_autocmd("TabNew", { callback = function() made_tabs = made_tabs + 1 end })
  local bufs_before = #api.nvim_list_bufs()
  outcome, why, same = failing(BROKEN.title_slug, "python3", "by_slug")
  api.nvim_del_autocmd(counting)
  ok(
    "a mount that raises after making its tab (the description breaks): failed",
    outcome == "failed" and why == REASONS.raised,
    vim.inspect { outcome, why }
  )
  ok("(it made a tab before it raised)", made_tabs >= 1, made_tabs)
  ok(
    "its tab and its new solution file are gone, the menu's window current again",
    same and solution_names(BROKEN.title_slug) == "",
    solution_names(BROKEN.title_slug)
  )
  ok(
    "its buffers are gone",
    #api.nvim_list_bufs() == bufs_before and vim.fn.bufexists(home .. "/true.broken-description.py") == 0,
    vim.inspect { #api.nvim_list_bufs(), bufs_before }
  )
  ok("and it is no problem of leetcode.nvim's", #questions() == 1)
  -- R1: a solution file that was there before the open is never deleted, in its language or another
  local broken_py, broken_cpp = home .. "/8.broken-description.py", home .. "/8.broken-description.cpp"
  local function lines_of(path) return vim.fn.filereadable(path) == 1 and vim.fn.readfile(path) or nil end
  vim.fn.writefile({ "# my solution" }, broken_py)
  vim.fn.writefile({ "// my other solution" }, broken_cpp)
  outcome, why, same = failing(BROKEN.title_slug, "python3", "by_slug")
  ok(
    "a mount that raises in a problem with solution files: failed, the tabs and window as they were",
    outcome == "failed" and why == REASONS.raised and same,
    vim.inspect { outcome, why, same }
  )
  ok(
    "and its solution files are still there, as they were",
    vim.deep_equal(lines_of(broken_py), { "# my solution" })
      and vim.deep_equal(lines_of(broken_cpp), { "// my other solution" }),
    solution_names(BROKEN.title_slug)
  )
  vim.fn.delete(broken_py)
  vim.fn.delete(broken_cpp)

  -- S7: LeetCode's answer names the problem in a form that is not opened (a slug that would run an Ex command, an
  -- id that would write outside the solutions directory), by every way leetcode.nvim opens a problem
  local data_dir = vim.fs.dirname(home)
  local function snapshot()
    return {
      tabs = #api.nvim_list_tabpages(),
      home = vim.fn.readdir(home),
      data = vim.fn.readdir(data_dir),
      questions = #questions(),
      win = api.nvim_get_current_win(),
    }
  end
  local graphql = {} -- the slug the next random draw and daily problem name
  lc.says.graphql = function(req)
    if has(req.body, "randomQuestion") then
      return {
        status = 200,
        body = vim.json.encode { data = { randomQuestion = { title_slug = graphql.slug, paid_only = false } } },
      }
    end
    if has(req.body, "todayRecord") then
      return {
        status = 200,
        body = vim.json.encode { data = { todayRecord = { question = { title_slug = graphql.slug } } } },
      }
    end
  end
  local unsafe_ways = {
    { "open_problem", function(slug) return plugin.open_problem(slug, "python3") end },
    {
      "the plugin's picker",
      function(slug) require("leetcode.picker.question").select(vim.deepcopy(plugin.problem_list().by_slug[slug])) end,
    },
    {
      ":Leet random",
      function(slug)
        graphql.slug = slug
        vim.cmd "Leet random"
      end,
    },
    {
      ":Leet daily",
      function(slug)
        graphql.slug = slug
        vim.cmd "Leet daily"
      end,
    },
  }
  for _, evil in ipairs { EVIL_SLUG, EVIL_ID } do
    for _, way in ipairs(unsafe_ways) do
      local name, open_it = unpack(way)
      local case = ("S7 %s, an answer with %s"):format(name, evil.title)
      api.nvim_set_current_win(menu_win)
      local before, mark_at = snapshot(), #notes
      local ran, way_outcome, way_why = pcall(open_it, evil.title_slug)
      local was_told = vim.wait(3000, function() return told(since(mark_at), plugin.UNSAFE_PROBLEM, ERROR) end, 10)
      vim.wait(50)
      ok(
        case
          .. ": told, nothing written, no command run, nothing opened (else leetcode.nvim changed: Question:mount no longer fetches through leetcode.api.question.by_title_slug)",
        ran and was_told and vim.deep_equal(snapshot(), before) and vim.g.leetcode_injected == nil,
        vim.inspect { ran or way_outcome, was_told, snapshot(), before, vim.g.leetcode_injected }
      )
      if name == "open_problem" then
        ok(case .. ": failed, a fixed reason", way_outcome == "failed" and way_why == REASONS.request, way_why)
      end
    end
  end
  lc.says.graphql = nil

  -- the language picker
  local picker = require "leetcode.picker"
  local language_picker, picked = picker.language, {}
  ---@diagnostic disable-next-line: duplicate-set-field
  picker.language = function(question, on_pick) picked[#picked + 1] = { question = question, on_pick = on_pick } end
  api.nvim_set_current_win(menu_win)
  tab_count = #api.nvim_list_tabpages()
  outcome, why = open(ADD.title_slug, "rust")
  picker.language = language_picker
  ok(
    "a language without a template: picker, no tab",
    outcome == "picker" and why == REASONS.picker and #picked == 1 and #api.nvim_list_tabpages() == tab_count,
    vim.inspect { outcome, why, #picked }
  )

  -------------------------------------------------------------------------------------------- the record
  --- Waits until leetcode.nvim has closed everything of its own after `how` (:Leet exit when not given).
  local function leave(how)
    local menu_buf = menu().bufnr
    if how then
      how()
    else
      vim.cmd "Leet exit"
    end
    wait_for(
      "LeetCode to close",
      function() return not api.nvim_buf_is_valid(menu_buf) and #questions() == 0 and plugin.tab_kind(0) == nil end
    )
    vim.wait(50)
  end
  local function enter()
    vim.cmd "Leet"
    wait_for("the menu", function() return plugin.signed_in() and line_of "Last Session" ~= nil end)
  end
  local function opened(slug, lang) assert(plugin.open_problem(slug, lang) == "opened", "could not open " .. slug) end
  local function tab_of(slug)
    return vim.iter(plugin.open_problems()):find(function(p) return p.slug == slug end).tabpage
  end

  close_all()
  vim.fn.delete(dir, "rf")
  opened("two-sum", "python3")
  opened(ADD.title_slug, "cpp")
  opened(LONGEST.title_slug, "python3")
  api.nvim_set_current_tabpage(tab_of(ADD.title_slug))
  vim.cmd "Leet menu"
  local exit_key = vim.fn.maparg("qa", "n", false, true)
  leave(exit_key.callback)
  record = last_session.read()
  ok(
    "the Exit button takes the record: the problems in tab order (else leetcode.nvim changed: its menu no longer closes problems through leetcode.command.q_close_all)",
    record
      and problems_of(record)
        == "two-sum:python3 add-two-numbers:cpp longest-substring-without-repeating-characters:python3",
    record_text()
  )
  ok(
    "pressed in the menu, current is the problem of the tab before",
    record and record.current == ADD.title_slug,
    record_text()
  )
  ok("the record is 0600, in a directory made 0700", mode_of(file) == "600" and mode_of(dir) == "700", mode_of(dir))
  ok(
    "and nothing else is left beside it",
    vim.deep_equal(vim.fn.readdir(dir), { "last_session.json" }),
    vim.inspect(vim.fn.readdir(dir))
  )

  enter()
  ok(
    "after :Leet exit and :Leet, one Last Session button",
    #vim.tbl_filter(function(line) return has(line, "Last Session") end, lines()) == 1
  )
  opened("two-sum", "python3")
  opened(LONGEST.title_slug, "cpp")
  leave()
  record = last_session.read()
  ok(
    ":Leet exit typed in a problem's tab takes the record, current that problem",
    record
      and problems_of(record) == "two-sum:python3 longest-substring-without-repeating-characters:cpp"
      and record.current == LONGEST.title_slug,
    record_text()
  )

  enter()
  opened(ADD.title_slug, "python3")
  api.nvim_exec_autocmds("VimLeavePre", { group = "user_leetcode_last_session", modeline = false })
  record = last_session.read()
  ok(
    "Neovim quitting with LeetCode open takes the record",
    record and problems_of(record) == "add-two-numbers:python3" and record.current == ADD.title_slug,
    record_text()
  )
  close_all()
  local kept = record_text()
  local kept_mtime = vim.uv.fs_stat(file).mtime
  vim.wait(20)
  leave()
  ok(
    "leaving with no problem open keeps the record from before",
    record_text() == kept and vim.deep_equal(vim.uv.fs_stat(file).mtime, kept_mtime),
    record_text()
  )
  ok("after leaving, the record's autocommands are gone", vim.fn.exists "#user_leetcode_last_session" == 0)

  enter()
  opened("two-sum", "python3")
  local function raising() error "stand-in hook failed" end
  -- (the failing hook first: the record's comes after it)
  plugin.remove_close_all_hook(last_session.save_open)
  plugin.add_close_all_hook(raising)
  plugin.add_close_all_hook(last_session.save_open)
  local mark = #notes
  leave()
  plugin.remove_close_all_hook(raising)
  ok(
    "a close-all hook that raises is told",
    told(since(mark), "LeetCode: a step before closing the problems failed", ERROR)
      and told(since(mark), "stand-in hook failed"),
    vim.inspect(since(mark))
  )
  record = last_session.read()
  ok(
    "and stops neither the hooks after it nor the exit",
    record and problems_of(record) == "two-sum:python3",
    record_text()
  )

  enter()
  opened(LONGEST.title_slug, "python3")
  kept = record_text()
  vim.fn.setfperm(dir, "r-x------")
  mark = #notes
  last_session.save_open()
  vim.fn.setfperm(dir, "rwx------")
  ok(
    "a record that cannot be written is told",
    told(since(mark), ("Could not write %s: the last LeetCode session is not kept"):format(file), WARN),
    vim.inspect(since(mark))
  )
  ok(
    "and leaves the record from before and nothing beside it",
    record_text() == kept and vim.deep_equal(vim.fn.readdir(dir), { "last_session.json" }),
    vim.inspect(vim.fn.readdir(dir))
  )
  write_record "{"
  mark = #notes
  last_session.save_open()
  ok(
    "a record that cannot be read is not replaced, and that is told",
    record_text() == "{"
      and told(since(mark), file .. " is not JSON: delete it to start afresh. The problems open now are not kept", WARN),
    vim.inspect(since(mark))
  )
  close_all()

  -- What save_open writes and how (json_file.write), with stand-ins for the open problems
  local open_problems = plugin.open_problems
  local stand_ins = {}
  ---@diagnostic disable-next-line: duplicate-set-field
  plugin.open_problems = function() return stand_ins end
  local function stand_in(i, lang) return { slug = "problem-" .. i, lang = lang or "python3", tabpage = -i } end
  -- S4: each problem once, at most MAX_PROBLEMS
  stand_ins = { stand_in(1), stand_in(1, "cpp") }
  for i = 2, last_session.MAX_PROBLEMS + 1 do
    stand_ins[#stand_ins + 1] = stand_in(i)
  end
  vim.fn.delete(file)
  mark = #notes
  last_session.save_open()
  record = last_session.read()
  ok(
    "save_open keeps a problem open in two languages once, in its first tab's language",
    record and has(problems_of(record), "problem-1:python3 problem-2:python3") and not has(problems_of(record), ":cpp"),
    record_text()
  )
  ok(
    ("and the first %d problems in tab order"):format(last_session.MAX_PROBLEMS),
    record
      and #record.problems == last_session.MAX_PROBLEMS
      and record.problems[last_session.MAX_PROBLEMS].slug == "problem-" .. last_session.MAX_PROBLEMS,
    record_text()
  )
  ok(
    "and tells what it left out",
    told(
      since(mark),
      ("%d problems were open: the last LeetCode session keeps the first %d, in tab order"):format(
        last_session.MAX_PROBLEMS + 1,
        last_session.MAX_PROBLEMS
      ),
      WARN
    ),
    vim.inspect(since(mark))
  )
  stand_ins = { stand_in(1) }
  -- S6: the file is on the disk before it replaces the record
  local calls, fsync, rename = {}, vim.uv.fs_fsync, vim.uv.fs_rename
  vim.uv.fs_fsync = function(...)
    calls[#calls + 1] = "fsync"
    return fsync(...)
  end
  vim.uv.fs_rename = function(...)
    calls[#calls + 1] = "rename"
    return rename(...)
  end
  last_session.save_open()
  vim.uv.fs_fsync, vim.uv.fs_rename = fsync, rename
  ok(
    "save_open syncs the new file before moving it over the record",
    table.concat(calls, " ") == "fsync rename",
    vim.inspect(calls)
  )
  -- S1: a symlink planted at the name of the file written beside the record is not followed
  local state_dir = vim.fs.dirname(dir)
  local victim = state_dir .. "/victim"
  local beside = ("%s.%d.tmp"):format(file, vim.uv.os_getpid())
  vim.fn.writefile({ "victim" }, victim)
  vim.fn.setfperm(victim, "rw-r--r--")
  assert(vim.uv.fs_symlink(victim, beside))
  stand_ins = { stand_in(2) }
  last_session.save_open()
  record = last_session.read()
  ok(
    "a symlink planted beside the record: its target is left as it was",
    vim.deep_equal(vim.fn.readfile(victim), { "victim" }) and mode_of(victim) == "644",
    vim.inspect { vim.fn.readfile(victim), mode_of(victim) }
  )
  ok(
    "and the record is written, nothing left beside it",
    record
      and problems_of(record) == "problem-2:python3"
      and vim.deep_equal(vim.fn.readdir(dir), { "last_session.json" }),
    vim.inspect { record_text(), vim.fn.readdir(dir) }
  )
  local json_file = require "user.json_file"
  local plain_dir = state_dir .. "/plain"
  local plain = plain_dir .. "/x.json"
  vim.fn.mkdir(plain_dir, "p")
  vim.fn.writefile({ "{}" }, plain_dir .. "/as-neovim-writes")
  assert(vim.uv.fs_symlink(victim, ("%s.%d.tmp"):format(plain, vim.uv.os_getpid())))
  ok(
    "json_file.write, not private: a symlink planted beside is not followed either",
    json_file.write(plain, { a = 1 }) and vim.deep_equal(vim.fn.readfile(victim), { "victim" }),
    vim.inspect(vim.fn.readfile(victim))
  )
  ok(
    "and the file has the mode Neovim gives a file it writes",
    mode_of(plain) == mode_of(plain_dir .. "/as-neovim-writes")
      and vim.deep_equal(vim.fn.readdir(plain_dir), { "as-neovim-writes", "x.json" }),
    vim.inspect { mode_of(plain), vim.fn.readdir(plain_dir) }
  )
  vim.fn.delete(plain_dir, "rf")
  vim.fn.delete(victim)
  -- S2: the record's directory is narrowed to the user, and refused when it is not the user's own directory
  vim.fn.setfperm(dir, "rwxr-xr-x")
  last_session.save_open()
  ok("save_open narrows a directory of wider modes to 0700", mode_of(dir) == "700", mode_of(dir))
  local elsewhere = state_dir .. "/elsewhere"
  vim.fn.mkdir(elsewhere, "p")
  assert(vim.uv.fs_rename(dir, dir .. ".away"))
  assert(vim.uv.fs_symlink(elsewhere, dir))
  mark = #notes
  last_session.save_open()
  local written_elsewhere = vim.fn.readdir(elsewhere)
  assert(vim.uv.fs_unlink(dir))
  assert(vim.uv.fs_rename(dir .. ".away", dir))
  vim.fn.delete(elsewhere, "rf")
  ok(
    "a symlink in the directory's place: nothing written through it, and told",
    #written_elsewhere == 0
      and told(since(mark), ("Could not write %s: the last LeetCode session is not kept"):format(file), WARN),
    vim.inspect { written_elsewhere, since(mark) }
  )
  plugin.open_problems = open_problems

  ----------------------------------------------------------------------------------------------- resume
  local confirms, confirm = {}, vim.fn.confirm
  local confirm_answer = 2
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.fn.confirm = function(...)
    confirms[#confirms + 1] = { ... }
    return confirm_answer
  end
  --- Presses l on the menu: the notifications it gave and the question requests it made.
  local function press_l()
    vim.cmd "Leet menu"
    local key = vim.fn.maparg("l", "n", false, true)
    assert(key.buffer == 1 and key.callback, "l is not mapped in the menu")
    local before_notes, before_asked = #notes, #lc.of "question"
    key.callback()
    return since(before_notes), vim.list_slice(lc.of "question", before_asked + 1)
  end
  local said

  config.auth.is_signed_in = false
  requests = #lc.requests
  said = press_l()
  config.auth.is_signed_in = true
  ok(
    "resume signed out: told, nothing sent",
    told(said, "Sign in to LeetCode first", WARN) and #lc.requests == requests,
    vim.inspect(said)
  )
  vim.fn.delete(file)
  said = press_l()
  ok("resume without a record: told", told(said, "No last LeetCode session to resume", INFO), vim.inspect(said))
  write_record "[1]"
  said, asked = press_l()
  ok(
    "resume with a damaged record: its reason as an error, nothing asked",
    told(said, damaged "no JSON object", ERROR) and #asked == 0,
    vim.inspect(said)
  )

  write_record {
    version = 1,
    problems = {
      { slug = ADD.title_slug, lang = "python3" },
      { slug = LONGEST.title_slug, lang = "cpp" },
      { slug = "two-sum", lang = "python3" },
    },
    current = LONGEST.title_slug,
  }
  said, asked = press_l()
  ok(
    "resume reopens the record's problems in its order, in their languages",
    open_list() == "add-two-numbers:python3 longest-substring-without-repeating-characters:cpp two-sum:python3",
    open_list()
  )
  ok(
    "fetching each once, in that order",
    slugs_asked(asked) == "add-two-numbers longest-substring-without-repeating-characters two-sum",
    slugs_asked(asked)
  )
  ok(
    "and ends in the current one's tab",
    api.nvim_get_current_tabpage() == tab_of(LONGEST.title_slug) and plugin.tab_kind(0) == "problem"
  )
  local wrong = stub.wrong_directories(started_in)
  ok("each reopened problem's tab works in LeetCode's directory, and no other does", wrong == "", wrong)
  ok(
    "told before and after, without a question",
    said[1]
      and said[1].msg == "Reopening 3 problems..."
      and said[#said].msg == "Reopened 3 of 3."
      and said[#said].level == INFO
      and #confirms == 0,
    vim.inspect(said)
  )
  said, asked = press_l()
  ok(
    "resume with all of them open: nothing asked, nothing said before, only where it went",
    #asked == 0 and #said == 1 and said[1].msg == "Reopened 3 of 3.",
    vim.inspect(said)
  )
  close_all()

  opened("two-sum", "python3")
  write_record {
    version = 1,
    problems = {
      { slug = "two-sum", lang = "python3" },
      { slug = MEDIAN.title_slug, lang = "python3" },
      { slug = ADD.title_slug, lang = "python3" },
      { slug = LONGEST.title_slug, lang = "python3" },
    },
  }
  lc.says.question = function(req) return stub.slug_asked(req) == ADD.title_slug and "403" or "by_slug" end
  said, asked = press_l()
  lc.says.question = "by_slug"
  ok(
    "resume stops at the first failed request: one request, for it (an open one is not fetched, a refused one does not stop)",
    slugs_asked(asked) == ADD.title_slug,
    slugs_asked(asked)
  )
  ok(
    "and says what was refused, where it stopped and what was not tried",
    said[#said].msg
        == "Reopened 1 of 4. Not reopened: median-of-two-sorted-arrays (Premium only). Stopped at add-two-numbers: " .. REASONS.request .. "; not tried: longest-substring-without-repeating-characters."
      and said[#said].level == WARN,
    said[#said] and said[#said].msg
  )
  ok("nothing else opened", open_list() == "two-sum:python3", open_list())

  local six = {}
  for i = 1, 6 do
    six[i] = { slug = "problem-" .. i, lang = "python3" }
  end
  close_all()
  write_record { version = 1, problems = six }
  said, asked = press_l()
  ok(
    "more than 5 to fetch: asked first",
    #confirms == 1
      and confirms[1][1] == "Reopen 6 problems? Each one is fetched from LeetCode."
      and confirms[1][2] == "&Yes\n&No"
      and confirms[1][3] == 2,
    vim.inspect(confirms)
  )
  ok("No sends nothing and opens nothing", #asked == 0 and #said == 0 and open_list() == "", vim.inspect(said))
  opened("two-sum", "python3")
  six[1] = { slug = "two-sum", lang = "python3" }
  write_record { version = 1, problems = six }
  said, asked = press_l()
  ok("5 to fetch, the 6th open: no question", #confirms == 1, vim.inspect(confirms))
  ok(
    "and the count before is of the problems to fetch",
    said[1] and said[1].msg == "Reopening 5 problems...",
    vim.inspect(said)
  )
  ok(
    "(and these 5, not in the problem list, are refused without a request)",
    #asked == 0 and told(said, "Reopened 1 of 6. Not reopened: problem-2 (" .. REASONS.not_listed),
    vim.inspect(said)
  )
  close_all()

  language_picker, picked = picker.language, {}
  ---@diagnostic disable-next-line: duplicate-set-field
  picker.language = function(question, on_pick) picked[#picked + 1] = { question = question, on_pick = on_pick } end
  write_record {
    version = 1,
    problems = { { slug = ADD.title_slug, lang = "rust" }, { slug = LONGEST.title_slug, lang = "python3" } },
  }
  said, asked = press_l()
  picker.language = language_picker
  ok(
    "resume stops at the language picker",
    #picked == 1
      and slugs_asked(asked) == ADD.title_slug
      and has(
        said[#said].msg,
        ("Stopped at add-two-numbers: %s; not tried: %s."):format(REASONS.picker, LONGEST.title_slug)
      ),
    said[#said] and said[#said].msg
  )
  vim.fn.confirm = confirm

  leave()
  local texts = vim.tbl_map(function(note) return note.msg end, notes)
  texts[#texts + 1] = stub.messages()
  ok("no notification or message holds a secret", not stub.leaked(texts), stub.leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

harness.finish(run, err)
