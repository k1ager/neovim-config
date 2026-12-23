-- LeetCode inside the whole configuration, signed in, with a problem open: the plugin's options
-- (lua/plugins/leetcode.lua), which LeetCode buffer a buffer is (lua/user/leetcode/buffers.lua) and the name of
-- solution files (lua/user/leetcode/plugin.lua), the look of the description, AstroNvim's sessions, the runner
-- after a failed request, the <Leader>L keys and the hidden keys of each kind of LeetCode buffer
-- (lua/user/leetcode/keys.lua, lua/user/hidden_keys.lua), saving and closing solutions and the reset
-- (lua/user/leetcode/solutions.lua), the browser keys (lua/user/leetcode/pages.lua), and what :Leet exit leaves.
--   tests/run.sh leetcode_problem
-- prints "ok: N checks", or what failed and exits with 1. Run it after changing those files, and before you keep
-- an update of leetcode.nvim, which-key or AstroNvim in lazy-lock.json: plugin.lua uses parts of the plugin that
-- are not its API, and the hidden keys are those the configuration has.
-- Nothing here reaches the network or starts a browser: LeetCode is the stand-in of tests/leetcode_stub.lua,
-- which serves one problem (Two Sum), and vim.ui.open is a stand-in too. The problem is opened as the plugin's
-- picker opens it, `Question(entry):mount()`. A headless Neovim answers every question with its default, so the
-- "No" to <Leader>x's question is checked by what it does (the buffer is unmodified before it goes).
-- Left to check by hand: the description beside the website (body at normal contrast, bold headings, code on a
-- faint box, the difficulty colours); a new problem in Python 3; quitting with LeetCode open keeps the dashboard's
-- Last Session from before; <Space> in a solution, the description, the testcase panel and the menu lists the groups;
-- <Leader>x answered No leaves the file as it was and closes the problem, Cancel closes nothing; <Leader>Lo and
-- each page of <Leader>LO open the right page (the forms of the editorial, solutions and submissions addresses).
-- Not checked: that nothing is written while Neovim quits (Neovim fires no BufHidden then, and v:exiting cannot
-- be set by a test).

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
-- (this test writes leetcode.nvim's cookie file and solution files in Neovim's cache and data directories)
stub.refuse_outside_run_sh "leetcode_problem"
local has, secret, leaked = stub.has, stub.secret, stub.leaked
local api = vim.api

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
--- Whether one of the notifications `notes_told` holds `piece`.
local function told(notes_told, piece)
  return vim.iter(notes_told):any(function(note) return has(note.msg, piece) end)
end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end

local lc = stub.install()
lc.says.question = "question"

local run, err = xpcall(function()
  -- which-key's setup ends on VimEnter, which comes after the -c commands this test runs in. Before :Leet: once
  -- loaded, leetcode.nvim would start on that VimEnter as well.
  require("lazy").load { plugins = { "which-key.nvim" } }
  api.nvim_exec_autocmds("VimEnter", { modeline = false })

  local buffers = require "user.leetcode.buffers"
  local plugin = require "user.leetcode.plugin"
  local home = buffers.home()

  ------------------------------------------------------------------------------------------- before :Leet
  ok(
    "buffers.home() is the solutions directory in Neovim's data directory",
    home == vim.fs.normalize(vim.fn.stdpath "data" .. "/leetcode"),
    home
  )
  ok("before :Leet no buffer is a LeetCode buffer, and asking loads nothing", buffers.kind(0) == nil)
  ok("and plugin.loaded() says so", not plugin.loaded())
  local sessions = require("astrocore").config.sessions
  ok(
    "AstroNvim's sessions ignore the solutions directory",
    vim.tbl_contains(sessions.ignore.dirs, home),
    vim.inspect(sessions.ignore.dirs)
  )

  ---------------------------------------------------------------------------------------------- signed in
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile(
    { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(secret "csrf-problem", secret "sess-problem") },
    cookie_file
  )
  vim.cmd "Leet"
  wait_for("the sign-in", plugin.signed_in)
  local config = require "leetcode.config"
  ok("new solutions are in Python 3", config.lang == "python3", config.lang)
  ok(
    "leetcode.nvim keeps its solutions in buffers.home()",
    config.storage.home:absolute() == home,
    config.storage.home:absolute()
  )
  ok("a reopened accepted problem keeps its code", config.user.editor.reset_previous_code == false)

  ------------------------------------------------------------------------------------------- file names
  local Question = require "leetcode-ui.question"
  for _, lang in ipairs(config.langs) do
    for _, id in ipairs { "16", "LCP 07" } do
      local fake = { q = { frontend_id = id, title_slug = "3sum-closest" }, lang = lang.slug }
      function fake.snippet() return "" end
      local path = Question.path(fake)
      local parsed = plugin.parse_solution_name(vim.fs.basename(path))
      ok(
        ("%s, id %q: the name Question:path gives parses back"):format(lang.slug, id),
        parsed and parsed.id == id and parsed.slug == "3sum-closest" and parsed.lang == lang.slug,
        vim.inspect { vim.fs.basename(path), parsed }
      )
      ok(
        ("%s, id %q: and is a solution file"):format(lang.slug, id),
        buffers.is_solution_file(path) and vim.fs.dirname(path) == home,
        path
      )
      vim.fn.delete(path)
    end
  end
  for _, name in ipairs {
    "__builtins__.pyi",
    ".ruff.toml",
    "leetcode_prelude.py",
    "notes",
    "1.two-sum.unknown",
    "1.two-sum.python9.py",
  } do
    ok(("%q is no solution's name"):format(name), plugin.parse_solution_name(name) == nil)
  end
  ok("a solution's name elsewhere is no solution file", not buffers.is_solution_file "/tmp/1.two-sum.py")
  local legacy = plugin.parse_solution_name "1.two-sum-python.py"
  ok(
    "a legacy name of Python 2 reads as a guess, as parse_solution_name says: the language in the slug, and python3",
    legacy and legacy.slug == "two-sum-python" and legacy.lang == "python3",
    vim.inspect(legacy)
  )

  -------------------------------------------------------------------------------------------- a problem
  local function questions() return _G._Lc_state.questions end
  Question(stub.problem_entry "todo"):mount()
  wait_for("the problem", function() return #questions() == 1 end)
  local q = questions()[1]
  local solution = q.bufnr
  ok(
    "a new problem's solution is <id>.<slug>.py in buffers.home()",
    api.nvim_buf_get_name(solution) == home .. "/1.two-sum.py",
    api.nvim_buf_get_name(solution)
  )
  ok("its solution is a solution", buffers.kind(solution) == "solution", buffers.kind(solution))
  local new_code = table.concat(api.nvim_buf_get_lines(solution, 0, -1, false), "\n")
  ok(
    "a new Python 3 solution has no import block",
    not has(new_code, "@leet imports") and has(new_code, "@leet start"),
    new_code
  )
  ok(
    ":Leet wrote the files that tell the language tools LeetCode's names",
    vim
      .iter({ "__builtins__.pyi", ".ruff.toml", "leetcode_prelude.py" })
      :all(function(name) return vim.fn.filereadable(home .. "/" .. name) == 1 end)
  )
  ok("its description is a pane", buffers.kind(q.description.bufnr) == "pane", buffers.kind(q.description.bufnr))
  ok("the menu is the menu", buffers.kind(plugin.menu_buffer()) == "menu")
  ok("its tab is a problem's", plugin.tab_kind(0) == "problem", plugin.tab_kind(0))
  local menu_win = _G._Lc_state.menu.winid
  ok("the menu's tab is the menu's", plugin.tab_kind(api.nvim_win_get_tabpage(menu_win)) == "menu")
  local problem_tab = api.nvim_get_current_tabpage()

  local leader = vim.g.mapleader
  --- The mapping of `lhs` in `mode` (n when not given) local to `buf`, or nil.
  local function own_map(buf, lhs, mode)
    local map = api.nvim_buf_call(buf, function() return vim.fn.maparg(lhs, mode or "n", false, true) end)
    return map.buffer == 1 and map or nil
  end
  local function is_noop(map) return map ~= nil and map.desc == "which_key_ignore" end
  --- The keys after <Leader>L that `buf` has (no shadows), sorted.
  local function leetcode_keys(buf)
    local found = {}
    for _, map in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
      local rest = vim.startswith(map.lhs, leader .. "L") and map.lhs:sub(#leader + 2) or ""
      if rest ~= "" and not is_noop(map) then found[#found + 1] = rest end
    end
    table.sort(found)
    return table.concat(found, " ")
  end
  local function sorted(...)
    local all = {}
    for _, list in ipairs { ... } do
      vim.list_extend(all, list)
    end
    table.sort(all)
    return table.concat(all, " ")
  end
  local MENU_KEYS = { "p", "P", "q", "m" }
  local PANEL_KEYS = { "c", "t", "n", "N", "a", "k", "g", "T", "u" }
  local PROBLEM_KEYS = sorted(
    { "r", "s", "x", "X", "j", "d", "D", "e", "w", "h", "i", "l", "y", "H", "R", "o", "O" },
    PANEL_KEYS,
    MENU_KEYS
  )
  ok(
    "a new problem's solution has the LeetCode keys from its first entry",
    leetcode_keys(solution) == PROBLEM_KEYS,
    leetcode_keys(solution)
  )
  ok(
    "and <Leader>x closes the problem there",
    (own_map(solution, "<Leader>x") or {}).desc == "Close problem",
    vim.inspect(own_map(solution, "<Leader>x"))
  )

  -- a solution file opened in a normal tab is no LeetCode buffer
  local other = home .. "/2.add-two-numbers.py"
  vim.fn.writefile({ "pass" }, other)
  vim.cmd.tabnew(other)
  ok("a solution file in a normal tab is no LeetCode buffer", buffers.kind(0) == nil, buffers.kind(0))
  ok("and its tab is none of LeetCode's", plugin.tab_kind(0) == nil, plugin.tab_kind(0))
  ok("and has no LeetCode keys", leetcode_keys(0) == "" and own_map(0, "<Leader>x") == nil, leetcode_keys(0))
  vim.cmd "bwipeout"
  vim.fn.delete(other)
  api.nvim_set_current_tabpage(problem_tab)

  ------------------------------------------------------------------------------------------------- keys
  -- decisions.md's lists, as the user gave them, of what goes after <Leader>
  local function hidden_in_solution(rest)
    return rest:match "^[gpTWSbj]" ~= nil or vim.tbl_contains({ "X", "q", "fg", "fp", "rE", "Ac", "uA", "tn" }, rest)
  end
  local function hidden_elsewhere(rest)
    return rest:match "^[fhuwtAdL]" == nil or vim.tbl_contains({ "fg", "fp", "uA", "tn", "Ai", "AR", "Ac" }, rest)
  end
  local function after_leader(lhs) return vim.startswith(lhs, leader) and lhs:sub(#leader + 1) or "" end
  --- Checks that `buf` has the LeetCode keys `keys` and hides exactly the <Leader> keys `hidden` says.
  local function check_kind(name, buf, hidden, keys)
    ok(name .. ": its LeetCode keys", leetcode_keys(buf) == keys, leetcode_keys(buf))
    for _, mode in ipairs { "n", "x" } do
      local wrong = {}
      for _, map in ipairs(api.nvim_get_keymap(mode)) do
        local rest = after_leader(map.lhs)
        if rest ~= "" and hidden(rest) ~= is_noop(own_map(buf, map.lhs, mode)) then wrong[#wrong + 1] = map.lhs end
      end
      for _, map in ipairs(api.nvim_buf_get_keymap(buf, mode)) do
        local rest = after_leader(map.lhs)
        if rest ~= "" and hidden(rest) and not is_noop(map) then wrong[#wrong + 1] = "its own " .. map.lhs end
      end
      ok(
        ("%s: every <Leader> key in mode %s is hidden or kept as decided"):format(name, mode),
        #wrong == 0,
        table.concat(wrong, " ")
      )
    end
  end
  check_kind("solution", solution, hidden_in_solution, PROBLEM_KEYS)
  ok(
    "solution: the Python buffer's own Jupyter keys are shadowed",
    is_noop(own_map(solution, "<Leader>jc")) and is_noop(own_map(solution, "<Leader>jv", "x")),
    vim.inspect(own_map(solution, "<Leader>jc"))
  )
  ok("solution: <Leader>d stays", not is_noop(own_map(solution, "<Leader>db")))
  check_kind("description", q.description.bufnr, hidden_elsewhere, PROBLEM_KEYS)
  check_kind("menu", plugin.menu_buffer(), hidden_elsewhere, sorted(MENU_KEYS))
  -- the testcase panel, which :Leet console shows and hides (tests/leetcode_panel.lua has the rest of it)
  local panel = require "user.leetcode.panel"
  local function panel_window() return panel.window(problem_tab) end
  if not panel_window() then vim.cmd "Leet console" end
  wait_for("the testcase panel", panel_window)
  api.nvim_set_current_win(panel_window())
  check_kind("a testcase", api.nvim_get_current_buf(), hidden_elsewhere, PROBLEM_KEYS)
  own_map(0, "<Leader>Lt").callback()
  check_kind("the result", api.nvim_win_get_buf(panel_window()), hidden_elsewhere, PROBLEM_KEYS)
  own_map(0, "<Leader>Lt").callback()
  vim.cmd "Leet console"
  ok(
    ":Leet console hides the panel again, and the solution has the focus",
    not panel_window() and api.nvim_get_current_win() == q.winid
  )
  local info = own_map(solution, "<Leader>Li")
  ok("<Leader>Li is the info key", info and info.desc == "Hints, topics, similar problems", vim.inspect(info))
  info.callback()
  wait_for("the info", function() return q.info.bufnr and q.info.visible end)
  ok("<Leader>Li runs :Leet info", q.info.visible)
  check_kind("info", q.info.bufnr, hidden_elsewhere, PROBLEM_KEYS)
  vim.cmd "Leet info"
  api.nvim_set_current_win(q.winid)

  vim.keymap.set("n", "<Leader>g~", "<Nop>", { desc = "made after the problem opened" })
  ok("a global key made after the entry is not hidden yet", own_map(solution, "<Leader>g~") == nil)
  api.nvim_set_current_win(q.description.winid)
  api.nvim_set_current_win(q.winid)
  ok("a global key made after the entry is hidden at the next entry", is_noop(own_map(solution, "<Leader>g~")))
  vim.keymap.del("n", "<Leader>g~")

  ------------------------------------------------------------------------------------------- the look
  local description = q.description.bufnr
  -- The highlight group drawn at the first `piece` on a line of the description.
  local function group_at(piece)
    for row, line in ipairs(api.nvim_buf_get_lines(description, 0, -1, false)) do
      local col = line:find(piece, 1, true)
      if col then
        local marks = api.nvim_buf_get_extmarks(description, -1, { row - 1, 0 }, { row - 1, -1 }, { details = true })
        for _, mark in ipairs(marks) do
          local start, details = mark[3], mark[4]
          if details.hl_group and start <= col - 1 and col - 1 < (details.end_col or start) then
            return details.hl_group
          end
        end
        return nil
      end
    end
  end
  local normal_fg = api.nvim_get_hl(0, { name = "Normal", link = false }).fg
  local function resolved(group) return api.nvim_get_hl(0, { name = group or "", link = false }) end
  local plain = group_at "Given an array"
  ok(
    "plain text of the description has the window's text colour, not the plugin's grey",
    plain and (resolved(plain).fg == nil or resolved(plain).fg == normal_fg),
    vim.inspect { plain, resolved(plain) }
  )
  local code = group_at "nums"
  ok(
    "inline code is drawn as ColorColumn, a faint box",
    code and api.nvim_get_hl(0, { name = code }).link == "ColorColumn",
    vim.inspect { code, code and api.nvim_get_hl(0, { name = code }) }
  )
  for _, piece in ipairs { "exactly one solution", "Example 1:", "Constraints:", "Input:" } do
    local group = group_at(piece)
    ok(
      ("%q is bold, in the text colour"):format(piece),
      group and resolved(group).bold == true and resolved(group).fg == normal_fg,
      vim.inspect { group, resolved(group) }
    )
  end

  ------------------------------------------------------------------------------------------- sessions
  local astro_buffer = require "astrocore.buffer"
  ok("LeetCode's directory is the working directory", vim.fn.getcwd() == home, vim.fn.getcwd())
  ok("with a problem open, there is no session to save", not astro_buffer.is_valid_session())
  vim.cmd.cd(vim.fn.stdpath "state")
  ok("the same buffers in another directory make a session", astro_buffer.is_valid_session())
  vim.cmd.cd(home)

  ----------------------------------------------------------------------------------- reopening accepted
  local mine = "        return [0, 1]  # mine"
  local range = q:editor_section_range "code"
  api.nvim_buf_set_lines(solution, range.end_i - 1, range.end_i, false, { mine })
  api.nvim_buf_call(solution, function() vim.cmd "silent write" end)
  q:unmount()
  wait_for("the problem to close", function() return #questions() == 0 end)
  Question(stub.problem_entry "ac"):mount()
  wait_for("the problem again", function() return #questions() == 1 end)
  vim.wait(100)
  local lines = api.nvim_buf_get_lines(questions()[1].bufnr, 0, -1, false)
  ok("reopening an accepted problem keeps the code", vim.tbl_contains(lines, mine), table.concat(lines, "\n"))
  ok("and resets nothing", not told(notes, "Previous code found and reset"), vim.inspect(notes))

  ------------------------------------------------------------------------------------------- the runner
  local errors = require "user.leetcode.errors"
  local Runner = require "leetcode.runner"
  ok("the problem's tab is current, for :Leet run", plugin.tab_kind(0) == "problem")
  --- `:Leet <command>` with requests of `kind` answered `says`, and the wait until the runner is free again: how
  --- many such requests went out, and what the user was told.
  local function run_code(command, kind, says)
    lc.says[kind] = says
    local before, told_before = #lc.of(kind), #notes
    vim.cmd("Leet " .. command)
    wait_for(command .. " to end", function() return #lc.of(kind) > before and not Runner.running end)
    vim.wait(200)
    return #lc.of(kind) - before, vim.list_slice(notes, told_before + 1)
  end
  for _, case in ipairs {
    { "a curl failure", { fail = 7 }, errors.curl_failure(7) },
    { "a failed start", "raise", errors.START_FAILED },
    { "an answer that is no JSON", { status = 200, body = "<html>" .. stub.MARK }, "not what leetcode.nvim expects" },
  } do
    local name, says, text = unpack(case)
    local _, notes_told = run_code("run", "interpret", says)
    ok(("a run that met %s: the user is told so"):format(name), told(notes_told, text), vim.inspect(notes_told))
    local sent
    sent, notes_told = run_code("run", "interpret", says)
    ok(
      ("a run that met %s left the runner free: the next run is sent"):format(name),
      sent == 1 and not told(notes_told, "Runner is busy"),
      vim.inspect { sent, notes_told }
    )
  end
  local sent, notes_told = run_code("submit", "submit", { status = 503, body = stub.MARK })
  ok("a submission that met a server error is sent exactly once", sent == 1, sent)
  ok(
    "and the user is told that it may have been recorded",
    told(notes_told, "LeetCode had a server error (HTTP 503)") and told(notes_told, vim.trim(errors.MAYBE_RECORDED)),
    vim.inspect(notes_told)
  )
  ok(
    "runs and submissions have curl's time limit",
    vim
      .iter(vim.list_extend(lc.of "interpret", lc.of "submit"))
      :all(function(req) return vim.tbl_contains(req.raw or {}, "--max-time") end)
  )

  ----------------------------------------------------------------------------------- solutions on close
  local solutions = require "user.leetcode.solutions"
  local file = home .. "/1.two-sum.py"
  local function on_disk() return table.concat(vim.fn.readfile(file), "\n") end
  local function closed()
    wait_for("the problem to close", function() return #questions() == 0 end)
  end
  --- The problem, open and current, with the unsaved edit `mark` in its code.
  local function edited(mark)
    if #questions() == 0 then
      Question(stub.problem_entry "todo"):mount()
      wait_for("the problem", function() return #questions() == 1 end)
    end
    local open = questions()[1]
    api.nvim_set_current_win(open.winid)
    local section = open:editor_section_range "code"
    api.nvim_buf_set_lines(open.bufnr, section.end_i - 1, section.end_i, false, { "        return []  # " .. mark })
    return open
  end
  edited "closed with :q"
  vim.fn.delete(vim.fn.undofile(file))
  vim.cmd "q"
  closed()
  ok(":q in a modified solution's window saves it", has(on_disk(), "closed with :q"), on_disk())
  ok(
    "and keeps its undo history in the undo file ('undofile')",
    vim.o.undofile and vim.fn.filereadable(vim.fn.undofile(file)) == 1,
    vim.fn.undofile(file)
  )
  edited "closed with :tabclose"
  vim.cmd "tabclose"
  closed()
  ok(":tabclose saves it", has(on_disk(), "closed with :tabclose"), on_disk())
  edited "closed with :q!"
  vim.cmd "q!"
  closed()
  ok(":q! does not", not has(on_disk(), "closed with :q!"), on_disk())
  local open = edited "answered No"
  -- (what a "No" to :confirm's question does before the buffer goes: a headless Neovim answers every question
  -- with its default)
  vim.bo[open.bufnr].modified = false
  vim.cmd "q"
  closed()
  ok("a solution made unmodified before it closes is not written", not has(on_disk(), "answered No"), on_disk())
  vim.cmd.tabnew(file)
  api.nvim_buf_set_lines(0, 0, 1, false, { "# edited in a tab of its own" })
  local bare = api.nvim_get_current_buf()
  vim.cmd "q"
  ok(
    "a solution file edited in a tab of its own is not written as it closes",
    not has(on_disk(), "edited in a tab of its own") and vim.bo[bare].modified,
    on_disk()
  )
  api.nvim_buf_delete(bare, { force = true })
  edited "cannot be written"
  -- (a directory in its place: a read-only file its owner can still write, after a question)
  vim.fn.delete(file)
  vim.fn.mkdir(file)
  local told_before = #notes
  vim.cmd "q"
  closed()
  vim.fn.delete(file, "d")
  ok(
    "a solution that cannot be written says so",
    told(vim.list_slice(notes, told_before + 1), "LeetCode: could not save " .. file .. " as its window closed"),
    vim.inspect(vim.list_slice(notes, told_before + 1))
  )

  open = edited "closed with <Leader>x"
  local close_key = own_map(open.bufnr, "<Leader>x")
  ok("<Leader>x is the close key", close_key and close_key.desc == "Close problem", vim.inspect(close_key))
  -- (astrocore.buffer.close would have switched the winfixbuf window to the tab's other buffer: E1513)
  local listed_too = vim.fn.bufadd(home .. "/notes.txt")
  vim.bo[listed_too].buflisted = true
  vim.t.bufs = { open.bufnr, listed_too }
  vim.v.errmsg = ""
  close_key.callback()
  closed()
  ok("<Leader>x closes the problem in a tab that lists a second buffer", vim.v.errmsg == "", vim.v.errmsg)
  ok("asking to save first (a headless Neovim answers Yes)", has(on_disk(), "closed with <Leader>x"), on_disk())
  api.nvim_buf_delete(listed_too, { force = true })
  open = edited "closed from another tab"
  vim.bo[open.bufnr].modified = false
  api.nvim_set_current_win(menu_win)
  solutions.close(open.bufnr)
  closed()
  ok("solutions.close closes a problem from another tab", #questions() == 0)
  ok("and refuses a buffer that is no problem's solution", not pcall(solutions.close, api.nvim_get_current_buf()))
  -- (a save that writes nothing leaves the buffer modified after the question, as Cancel does: a headless Neovim
  -- answers Yes)
  open = edited "kept as after Cancel"
  local writes_nothing = api.nvim_create_autocmd("BufWriteCmd", { buffer = open.bufnr, callback = function() end })
  local close_ran, close_err = pcall(own_map(open.bufnr, "<Leader>x").callback)
  vim.wait(100)
  api.nvim_del_autocmd(writes_nothing)
  ok("<Leader>x whose question leaves the solution modified raises nothing", close_ran, close_err)
  ok(
    "and the problem stays open",
    #questions() == 1 and questions()[1] == open and api.nvim_buf_is_loaded(open.bufnr) and vim.bo[open.bufnr].modified
  )

  open = edited "to be reset"
  local reset_key = own_map(open.bufnr, "<Leader>LR")
  ok("<Leader>LR is the reset key", reset_key and reset_key.desc == "Reset the code to LeetCode's template")
  local asked, select = {}, vim.ui.select
  local function answering(answer)
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.ui.select = function(items, opts, on_choice)
      asked[#asked + 1] = { items = items, prompt = opts.prompt }
      on_choice(answer)
    end
    reset_key.callback()
    vim.ui.select = select
  end
  local function text() return table.concat(api.nvim_buf_get_lines(open.bufnr, 0, -1, false), "\n") end
  answering "No"
  ok(
    "<Leader>LR asks first, No first",
    #asked == 1 and vim.deep_equal(asked[1].items, { "No", "Yes" }) and has(asked[1].prompt, "Reset"),
    vim.inspect(asked)
  )
  ok("and No keeps the code", has(text(), "to be reset"), text())
  answering "Yes"
  ok(
    "Yes puts LeetCode's template back",
    not has(text(), "to be reset") and has(text(), "def twoSum(self, nums: List[int], target: int)"),
    text()
  )

  ---------------------------------------------------------------------------------------------- browser
  local pages = require "user.leetcode.pages"
  local link = "https://leetcode.com/problems/two-sum/"
  local opened, open_fails = {}, nil
  local ui_open = vim.ui.open
  -- (no browser starts)
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.ui.open = function(url)
    opened[#opened + 1] = url
    if open_fails then return nil, open_fails end
    return {}, nil
  end
  local auth = require("leetcode.config").auth
  auth.is_signed_in = false
  own_map(open.bufnr, "<Leader>Lo").callback()
  ok("<Leader>Lo opens the problem's page, signed out too", vim.deep_equal(opened, { link }), vim.inspect(opened))
  auth.is_signed_in = true
  local page_key = own_map(open.bufnr, "<Leader>LO")
  ok("<Leader>LO is the key of the pages", page_key and page_key.desc == "Open a page in the browser")
  for label, url in pairs {
    Problem = link,
    Editorial = link .. "editorial/",
    Solutions = link .. "solutions/",
    Submissions = link .. "submissions/",
  } do
    opened = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.ui.select = function(items, opts, on_choice)
      on_choice(vim.iter(items):find(function(item) return opts.format_item(item) == label end))
    end
    page_key.callback()
    vim.ui.select = select
    ok(("<Leader>LO, %s: opens %s"):format(label, url), vim.deep_equal(opened, { url }), vim.inspect(opened))
  end
  ok("a link of another form gives no page", pages.url("https://leetcode.com/somewhere", "editorial") == nil)
  ok("an unknown page is an error", not pcall(pages.url, link, "discussions"))
  -- (the link comes from LeetCode's answers)
  for _, bad in ipairs {
    "https://leetcode.com.example.org/problems/two-sum/",
    "https://example.org/problems/two-sum/",
    "https://leetcode.cn/problems/two-sum/",
    "http://leetcode.com/problems/two-sum/",
    "file:///etc/passwd",
    "https://leetcode.com/problems/two-sum/x/",
    "https://leetcode.com/problems/two-sum/?next=x",
    "https://leetcode.com/problems/two-sum",
    "https://leetcode.com/problems/two_sum/",
    "https://leetcode.com/problems/two%20sum/",
    "https://leetcode.com/problems/../",
  } do
    open.cache.link = bad
    opened, told_before = {}, #notes
    pages.open "problem"
    pages.open "editorial"
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.ui.select = function(items, _, on_choice) on_choice(items[3]) end
    pages.pick()
    vim.ui.select = select
    local refusals = vim.tbl_filter(
      function(note) return has(note.msg, "LeetCode: the problem's link is not of the form") end,
      vim.list_slice(notes, told_before + 1)
    )
    ok(
      ("the link %s opens nothing, from any page, and the user is told"):format(bad),
      #opened == 0 and #refusals == 3 and not has(refusals[1].msg, bad),
      vim.inspect { opened, vim.list_slice(notes, told_before + 1) }
    )
  end
  open.cache.link = link
  opened, open_fails = {}, "no handler found"
  told_before = #notes
  pages.open "problem"
  ok(
    "a browser that cannot be started is told",
    told(vim.list_slice(notes, told_before + 1), "LeetCode: could not open " .. link .. ": no handler found"),
    vim.inspect(vim.list_slice(notes, told_before + 1))
  )
  open_fails, opened = nil, {}
  api.nvim_set_current_win(menu_win)
  told_before = #notes
  pages.open "problem"
  pages.pick()
  ok(
    "in a tab without a problem nothing opens, and the user is told",
    #opened == 0
      and #vim.tbl_filter(
          function(note) return note.msg == "LeetCode: no problem is open in this tab." end,
          vim.list_slice(notes, told_before + 1)
        )
        == 2,
    vim.inspect(vim.list_slice(notes, told_before + 1))
  )
  vim.ui.open = ui_open

  ------------------------------------------------------------------------------------- another language
  open = edited "before :Leet lang"
  local python3_buf = open.bufnr
  open:change_lang "python"
  wait_for("Python 2", function() return open.lang == "python" and open.bufnr ~= python3_buf end)
  local python2_buf = open.bufnr
  ok(":Leet lang saves the solution it leaves", has(on_disk(), "before :Leet lang"), on_disk())
  ok(
    "the new language's solution has the LeetCode keys at once",
    leetcode_keys(python2_buf) == PROBLEM_KEYS,
    leetcode_keys(python2_buf)
  )
  -- the old language's buffer, which leetcode.nvim keeps loaded, shown in a tab of its own: no LeetCode buffer
  vim.cmd("tab sbuffer " .. python3_buf)
  ok(
    "a solution entered in a tab of its own loses the LeetCode keys",
    leetcode_keys(python3_buf) == "" and own_map(python3_buf, "<Leader>x") == nil,
    leetcode_keys(python3_buf)
  )
  ok(
    "and gets its Jupyter keys back",
    (own_map(python3_buf, "<Leader>jc") or {}).desc == "Jupyter: run cell"
      and (own_map(python3_buf, "<Leader>jv", "x") or {}).desc == "Jupyter: run selection",
    vim.inspect(own_map(python3_buf, "<Leader>jc"))
  )
  vim.cmd "tabclose"
  api.nvim_set_current_win(open.winid)
  open:change_lang "python3"
  wait_for("Python 3 again", function() return open.lang == "python3" and open.bufnr == python3_buf end)
  ok(
    "switched back to a language it had, the solution has the LeetCode keys again",
    leetcode_keys(python3_buf) == PROBLEM_KEYS,
    leetcode_keys(python3_buf)
  )
  local function lang_shown(lang, buf)
    wait_for(lang, function() return open.lang == lang and (buf == nil or open.bufnr == buf) end)
  end

  -- a solution that cannot be saved as :Leet lang leaves it: its buffer stays, and so do its edits
  edited "kept as :Leet lang leaves it"
  vim.fn.delete(file)
  vim.fn.mkdir(file)
  told_before = #notes
  open:change_lang "python"
  lang_shown("python", python2_buf)
  vim.fn.delete(file, "d")
  local lang_notes = vim.list_slice(notes, told_before + 1)
  ok(
    "a solution :Leet lang leaves that cannot be saved says that its edits stay",
    told(lang_notes, "LeetCode: could not save " .. file .. " as it was hidden")
      and told(lang_notes, "Its edits stay in the buffer, unsaved.")
      and not told(lang_notes, "lost"),
    vim.inspect(lang_notes)
  )
  ok(
    "and they stay",
    api.nvim_buf_is_loaded(python3_buf)
      and vim.bo[python3_buf].modified
      and has(table.concat(api.nvim_buf_get_lines(python3_buf, 0, -1, false), "\n"), "kept as :Leet lang leaves it")
  )
  api.nvim_buf_call(python3_buf, function() vim.cmd "silent write" end)

  -- a solution :bdelete'd while another language is shown (it keeps its buffer number), shown again
  open:change_lang "cpp"
  lang_shown "cpp"
  local cpp_buf = open.bufnr
  open:change_lang "python3"
  lang_shown("python3", python3_buf)
  vim.cmd.bdelete(cpp_buf)
  open:change_lang "cpp"
  lang_shown("cpp", cpp_buf)
  ok(
    "a solution :bdelete'd while hidden has the LeetCode keys when shown again",
    leetcode_keys(cpp_buf) == PROBLEM_KEYS,
    leetcode_keys(cpp_buf)
  )
  -- (opening a language whose buffer was not loaded takes the keys out of the hidden solutions, through
  -- keys.on_problem_open; switching to a loaded one does not: the Python 2 and C++ buffers keep theirs, for
  -- :Leet exit to take out)
  open:change_lang "python"
  lang_shown("python", python2_buf)
  open:change_lang "python3"
  lang_shown("python3", python3_buf)

  ---------------------------------------------------------------------------------------- which-key
  --- The keys which-key lists after <Leader> in the current buffer.
  local function popup()
    local mode = require("which-key.buf").get { buf = api.nvim_get_current_buf(), mode = "n", update = true }
    local node = mode.tree:find(leader)
    local keys = {}
    for _, child in ipairs(node and node:children() or {}) do
      keys[#keys + 1] = child.key
    end
    table.sort(keys)
    return table.concat(keys, " ")
  end
  local open_tab = api.nvim_win_get_tabpage(open.winid)
  if not panel.window(open_tab) then vim.cmd "Leet console" end
  wait_for("the testcase panel", function() return panel.window(open_tab) end)
  for _, case in ipairs {
    { "solution", open.winid, "/ A L c d f h l r t u w x z" },
    { "description", open.description.winid, "A L d f h t u w" },
    { "testcase panel", panel.window(open_tab), "A L d f h t u w" },
    { "menu", menu_win, "A L d f h t u w" },
  } do
    local name, win, groups = unpack(case)
    api.nvim_set_current_win(win)
    ok(("which-key lists the groups of the %s"):format(name), popup() == groups, popup())
  end
  api.nvim_set_current_win(open.winid)

  -------------------------------------------------------------------------------------------- leaving
  -- (a key taken out of the old Python 2 buffer behind keys.lua's back: taking its keys out fails, and the C++
  -- buffer, after it in the list, must still lose its own)
  vim.keymap.del("n", "<Leader>Lr", { buffer = python2_buf })
  ok("the C++ solution comes after the Python 2 one", cpp_buf > python2_buf)
  edited "before :Leet exit"
  told_before = #notes
  vim.cmd "Leet exit"
  wait_for("LeetCode to close", function() return plugin.menu_buffer() == nil and #questions() == 0 end)
  vim.wait(50)
  ok(":Leet exit saves a modified solution", has(on_disk(), "before :Leet exit"), on_disk())
  local leave_notes = vim.list_slice(notes, told_before + 1)
  ok(
    "a buffer whose keys cannot all be taken out is told",
    told(leave_notes, "LeetCode: some keys could not be taken out of buffer " .. python2_buf),
    vim.inspect(leave_notes)
  )
  local left = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    for _, mode in ipairs { "n", "x" } do
      for _, map in ipairs(api.nvim_buf_get_keymap(buf, mode)) do
        local broken_on_purpose = buf == python2_buf and not is_noop(map)
        if
          not broken_on_purpose
          and (is_noop(map) or vim.startswith(map.lhs, leader .. "L") or map.desc == "Close problem")
        then
          left[#left + 1] = ("%s: %s %s"):format(api.nvim_buf_get_name(buf), mode, map.lhs)
        end
      end
    end
  end
  ok(
    "after :Leet exit no buffer has a LeetCode key or a shadow (but the Python 2 one its remaining keys)",
    #left == 0,
    table.concat(left, "\n")
  )
  ok(
    "the old language's buffer, still loaded, has its Jupyter keys back",
    api.nvim_buf_is_valid(python2_buf)
      and (own_map(python2_buf, "<Leader>jc") or {}).desc == "Jupyter: run cell"
      and (own_map(python2_buf, "<Leader>jv", "x") or {}).desc == "Jupyter: run selection",
    vim.inspect(api.nvim_buf_is_valid(python2_buf) and own_map(python2_buf, "<Leader>jc"))
  )
  ok(
    "and nothing of LeetCode's autocommands is left",
    vim.fn.exists "#user_leetcode_keys" == 0 and vim.fn.exists "#user_leetcode_solutions" == 0
  )

  ------------------------------------------------------------------------------------------------ end
  local texts = vim.tbl_map(function(note) return note.msg end, notes)
  texts[#texts + 1] = stub.messages()
  ok("no notification or message holds a secret", not leaked(texts), leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

harness.finish(run, err)
