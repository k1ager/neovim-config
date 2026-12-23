-- The LeetCode view in neo-tree inside the whole configuration (lua/user/leetcode/tree/, and
-- lua/user/leetcode/localrun/anchor.lua, which closes it with its problem), with what it uses of
-- lua/user/leetcode/plugin.lua, lua/plugins/neo-tree.lua, lua/plugins/astrocore.lua and lua/plugins/leetcode.lua.
--   bash tests/run.sh leetcode_tree
-- Run it after changing those files, and before keeping an update of leetcode.nvim, neo-tree or AstroNvim in
-- lazy-lock.json: the view relies on parts of them that are not their API.

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
-- (this test writes leetcode.nvim's files and the last session in Neovim's cache, data and state directories)
stub.refuse_outside_run_sh "leetcode_tree"
local has = stub.has
local api = vim.api
local base = assert(vim.uv.fs_realpath(assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/leetcode-tree.XXXXXX"))))

-- Neovim quitting before the end would end this test with 0, as if it had passed.
local ending = false
api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    if ending then return end
    vim.fn.delete(base, "rf")
    io.stderr:write "Neovim quit before the test ended\n"
    vim.cmd "cquit 1"
  end,
})

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level, opts) notes[#notes + 1] = { msg = msg, level = level, title = (opts or {}).title } end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 5000, cond, 10), "timed out waiting for " .. what) end
local function press(keys) api.nvim_feedkeys(vim.keycode(keys), "mx", false) end
-- Runs what Neovim has scheduled (neo-tree hands the focus back that way). A vim.wait whose condition already holds
-- returns before running it, and it would run in a later section instead.
local function settle() vim.wait(30) end

local lc = stub.install()
lc.says.question = "by_slug"
local function question(id, slug, title, difficulty, paid)
  local q = stub.question_like {
    id = id,
    frontend_id = id,
    title = title,
    title_slug = slug,
    difficulty = difficulty,
    is_paid_only = paid or false,
  }
  lc.questions[slug] = vim.deepcopy(q)
  return q
end
local TWO = stub.QUESTION
local ADD = question("2", "add-two-numbers", "Add Two Numbers", "Medium")
local LONGEST = question("3", "longest-substring", "Longest Substring", "Medium")
local MEDIAN = question("4", "median-of-two-sorted-arrays", "Median of Two Sorted Arrays", "Hard", true)
local ZIGZAG = question("6", "zigzag-conversion", "Zigzag Conversion", "Medium")
local REVERSE = question("7", "reverse-integer", "Reverse Integer", "Medium")

local run, err = xpcall(function()
  local items = require "user.leetcode.tree.items"

  ---------------------------------------------------------------------------------------- the rows, alone
  local function ids(list)
    return table.concat(
      vim.tbl_map(function(item)
        if not item.children then return item.id end
        return item.id
          .. "("
          .. table.concat(vim.tbl_map(function(child) return child.id end, item.children), " ")
          .. ")"
      end, list),
      " "
    )
  end
  local function file(name, slug, lang, id, mtime)
    return { name = name, path = "/x/" .. name, slug = slug, lang = lang, frontend_id = id, mtime = mtime }
  end
  local known = {
    open = {
      {
        slug = "a",
        lang = "cpp",
        frontend_id = "1",
        title = "A",
        difficulty = "Easy",
        bufnr = 5,
        winid = 1001,
        tabpage = 7,
      },
    },
    last = { version = 1, problems = { { slug = "a", lang = "python3" }, { slug = "b", lang = "python3" } } },
    files = {
      file("1.a.py", "a", "python3", "1", 9),
      file("2.b.py", "b", "python3", "2", 8),
      file("3.c.py", "c", "python3", "3", 3),
      file("3.c.cpp", "c", "cpp", "3", 4),
      file("4.d.py", "d", "python3", "4", 5),
      file("5.e.py", "e", "python3", "5", 6),
    },
    list = {
      by_slug = {
        a = { title = "A", frontend_id = "1", difficulty = "Easy", status = "ac", paid_only = false },
        b = { title = "B", frontend_id = 2, difficulty = "Medium", status = "notac", paid_only = false },
        c = { title = "C", frontend_id = "3", difficulty = "Hard", status = "ac", paid_only = true },
        e = { title = "E", frontend_id = "5", difficulty = "Easy", status = "todo", paid_only = false },
      },
    },
    tab = 7,
    width = 30,
  }
  local roots, expanded = items.build(known)
  ok(
    "rows: one root row holds the rest (neo-tree expands the first row at every draw)",
    #roots == 1 and roots[1].id == "root" and roots[1].name == "LeetCode",
    vim.inspect(roots)
  )
  --- The rows below the root.
  local function build() return items.build(known)[1].children end
  local built = build()
  ok(
    "rows: groups in their order, each problem once, in the first group it fits, newest file first",
    ids(built)
      == "group:open(problem:open:7) group:last(problem:last:b) group:progress(problem:progress:e problem:progress:d) group:solved(problem:solved:c)",
    ids(built)
  )
  ok(
    "rows: the groups that start expanded are all but Solved",
    table.concat(expanded, " ") == "group:open group:last group:progress",
    vim.inspect(expanded)
  )
  local function child(group_at, at) return built[group_at].children[at] end
  ok(
    "rows: '<id>. <title>' from the open problem, the list, or a file's name and slug",
    child(1, 1).name == "1. A"
      and child(2, 1).name == "2. B"
      and child(3, 1).name == "5. E"
      and child(3, 2).name == "4. d"
      and child(4, 1).name == "3. C",
    vim.inspect(vim.tbl_map(function(group)
      return vim.tbl_map(function(c) return c.name end, group.children)
    end, built))
  )
  ok(
    "rows: an open problem keeps its window and buffer, and the marker is on the tab's problem",
    child(1, 1).extra.winid == 1001
      and child(1, 1).extra.bufnr == 5
      and child(1, 1).extra.current
      and not child(2, 1).extra.current,
    vim.inspect(child(1, 1).extra)
  )
  ok(
    "rows: status and Premium come from the list",
    child(4, 1).extra.status == "ac" and child(4, 1).extra.paid_only == true and child(3, 2).extra.status == nil,
    vim.inspect(child(4, 1).extra)
  )
  known.list, known.last, known.last_problem =
    nil, nil, "/state/nvim/leetcode/last_session.json is damaged (x): delete it to start afresh"
  built = build()
  ok(
    "rows without a list: a message first, every file in progress, ids and slugs",
    ids(built)
      == "message:1 message:2 message:3 group:open(problem:open:7) group:last(message:4 message:5 message:6) group:progress(problem:progress:b problem:progress:e problem:progress:d problem:progress:c)",
    ids(built)
  )
  ok(
    "rows: a message is cut between words to the width",
    built[1].name == "Titles and status come with"
      and built[2].name == "the problem list: home page"
      and built[3].name == "> Problems > List",
    vim.inspect { built[1].name, built[2].name, built[3].name }
  )
  ok(
    "rows: a damaged record's message is in the Last session group, a word too long a line of its own",
    built[5].children[1].name == "/state/nvim/leetcode/last_session.json"
      and built[5].children[2].name == "is damaged (x): delete it"
      and built[5].children[3].name == "to start afresh",
    vim.inspect(built[5].children)
  )
  known.list_problem = "/c/problemlist is not JSON"
  built = build()
  ok(
    "rows: an unreadable list's message names the reason",
    table.concat(vim.tbl_map(function(item) return item.type == "message" and item.name or "" end, built), " "):find(
      "The problem list could not be read (/c/problemlist is not JSON): update it from the home page, Cache > Update",
      1,
      true
    ),
    vim.inspect(built)
  )
  -- R2: a problem open in two languages (leetcode.nvim allows it) has a row per tab, the marker on its tab's
  known.list, known.list_problem, known.last_problem = { by_slug = {} }, nil, nil
  known.open = {
    { slug = "a", lang = "cpp", bufnr = 5, winid = 1001, tabpage = 7 },
    { slug = "a", lang = "python3", bufnr = 6, winid = 1002, tabpage = 8 },
  }
  known.last = { version = 1, problems = { { slug = "a", lang = "python3" } } }
  known.files, known.tab = { file("1.a.py", "a", "python3", "1", 9) }, 8
  built = build()
  ok(
    "rows: a problem open in two languages has a row per tab, and no row in a later group",
    ids(built) == "group:open(problem:open:7 problem:open:8)",
    ids(built)
  )
  ok(
    "rows: the marker is on the row of the view's tab only",
    #built[1].children == 2 and not built[1].children[1].extra.current and built[1].children[2].extra.current,
    vim.inspect(built[1].children)
  )
  -- S5: rows whose slug and language, joined by ":", read the same
  known.open, known.files = {}, {}
  known.last = { version = 1, problems = { { slug = "a", lang = "b:c" }, { slug = "a:b", lang = "c" } } }
  built = build()
  local last_ids = vim.tbl_map(function(row) return row.id end, built[1].children)
  ok(
    "rows: ids differ whatever a slug and a language hold",
    #last_ids == 2 and last_ids[1] ~= last_ids[2],
    vim.inspect(last_ids)
  )
  known.open, known.files, known.last, known.last_problem = {}, {}, nil, nil
  known.list = { by_slug = {} }
  ok("rows: nothing known, nothing drawn", #build() == 0)

  --------------------------------------------------------------------------------- before :Leet, outside
  -- which-key's setup ends on VimEnter, which comes after the -c commands this test runs in. Before :Leet: once
  -- loaded, leetcode.nvim would start on that VimEnter as well.
  require("lazy").load { plugins = { "which-key.nvim" } }
  api.nvim_exec_autocmds("VimEnter", { modeline = false })
  local plugin = require "user.leetcode.plugin"
  local anchor = require "user.leetcode.localrun.anchor"
  local view = require "user.leetcode.tree.view"
  local cleanup = vim.tbl_map(
    function(au) return au.event end,
    api.nvim_get_autocmds { group = "leetcode_tree_cleanup" }
  )
  table.sort(cleanup)
  ok(
    "the cleanup's autocommands exist from startup",
    table.concat(cleanup, " ") == "QuitPre WinClosed",
    vim.inspect(cleanup)
  )
  local asked = 0
  for _, name in ipairs { "open_problems", "menu_buffer", "tab_kind" } do
    local original = plugin[name]
    plugin[name] = function(...)
      asked = asked + 1
      return original(...)
    end
  end
  local origin = api.nvim_get_current_tabpage()
  vim.cmd.cd(base)
  local other_path = base .. "/other.txt"
  vim.fn.writefile({ "other" }, other_path)
  vim.cmd.edit(other_path)
  local other = api.nvim_get_current_buf()
  vim.cmd "split"
  vim.cmd "close"
  vim.cmd "split"
  vim.cmd "quit"
  vim.cmd "tabnew"
  vim.cmd "tabclose"
  ok(
    "before :Leet, closing windows asks nothing of leetcode.nvim and loads neither it nor neo-tree",
    asked == 0 and not plugin.loaded() and package.loaded["neo-tree"] == nil,
    vim.inspect { asked, plugin.loaded(), package.loaded["neo-tree"] ~= nil }
  )

  ------------------------------------------------------------------------------------------------- :Leet
  local cookie_file = vim.fn.stdpath "cache" .. "/leetcode/cookie"
  vim.fn.mkdir(vim.fs.dirname(cookie_file), "p")
  vim.fn.writefile(
    { ("csrftoken=%s; LEETCODE_SESSION=%s"):format(stub.secret "csrf-tree", stub.secret "sess-tree") },
    cookie_file
  )
  local tabs_before = #api.nvim_list_tabpages()
  vim.cmd "Leet"
  ok("leetcode.nvim runs non-standalone: :Leet opened a tab page", #api.nvim_list_tabpages() == tabs_before + 1)
  wait_for("the sign-in", plugin.signed_in)
  local menu_tab = api.nvim_get_current_tabpage()
  local config = require "leetcode.config"
  local home = config.storage.home:absolute()
  local last_file = require("user.leetcode.last_session").file
  vim.fn.delete(last_file)
  stub.write_problem_list {
    stub.problem_entry("ac", TWO),
    stub.problem_entry("notac", ADD),
    stub.problem_entry("todo", LONGEST),
    stub.problem_entry("todo", MEDIAN),
    stub.problem_entry("ac", ZIGZAG),
    stub.problem_entry("todo", REVERSE),
  }
  local list_file = config.storage.cache:joinpath("problemlist").filename
  local now = os.time()
  for name, age in pairs {
    ["2.add-two-numbers.py"] = 100,
    ["4.median-of-two-sorted-arrays.py"] = 200,
    ["7.reverse-integer.cpp"] = 300,
    ["6.zigzag-conversion.cpp"] = 400,
    ["notes.txt"] = 50,
  } do
    vim.fn.writefile({ "# " .. name }, home .. "/" .. name)
    assert(vim.uv.fs_utime(home .. "/" .. name, now - age, now - age))
  end
  local function open(slug, lang)
    local outcome, why = plugin.open_problem(slug, lang)
    assert(outcome == "opened", ("could not open %s: %s"):format(slug, tostring(why)))
    return vim.iter(plugin.open_problems()):find(function(p) return p.slug == slug end)
  end
  local p_two = open("two-sum", "python3")
  local p_longest = open(LONGEST.title_slug, "cpp")
  api.nvim_set_current_tabpage(menu_tab)
  --- The id of the open problem `p`'s row.
  local function open_row(p) return "problem:open:" .. p.tabpage end

  ---------------------------------------------------------------------------------------- \ in LeetCode
  local tree = require "user.leetcode.tree"
  local function tree_win(tab)
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab or 0)) do
      if vim.bo[api.nvim_win_get_buf(win)].filetype == "neo-tree" then return win end
    end
  end
  --- The view's state in `tab` (the current one when nil), once drawn there.
  local function view_state(tab)
    tab = tab or api.nvim_get_current_tabpage()
    local win = tree_win(tab)
    if not win or vim.b[api.nvim_win_get_buf(win)].neo_tree_source ~= tree.name then return nil end
    local state = require("neo-tree.sources.manager").get_state(tree.name, tab)
    return state._ready and state.winid == win and state or nil
  end
  local function wait_view(tab)
    wait_for("the view", function() return view_state(tab) end)
    settle()
    return assert(view_state(tab))
  end
  local function lines(state) return api.nvim_buf_get_lines(state.bufnr, 0, -1, false) end
  --- The groups and the problems in each, as "<group>: <slug>:<lang> ...; ...".
  local function layout(state)
    local parts = {}
    for _, node in ipairs(state.tree:get_nodes "root") do
      if node.type == "group" then
        local rows = {}
        for _, id in ipairs(node:get_child_ids()) do
          local row = state.tree:get_node(id)
          if row.type == "problem" then rows[#rows + 1] = row.extra.slug .. ":" .. row.extra.lang end
        end
        parts[#parts + 1] = node.id:sub(#"group:" + 1) .. ": " .. table.concat(rows, " ")
      end
    end
    return table.concat(parts, "; ")
  end
  --- The text of every message row, in order.
  local function message_text(state)
    local texts = {}
    local function walk(nodes)
      for _, node in ipairs(nodes) do
        if node.type == "message" then texts[#texts + 1] = node.name end
        if node:has_children() then
          walk(vim.tbl_map(function(id) return state.tree:get_node(id) end, node:get_child_ids()))
        end
      end
    end
    walk(state.tree:get_nodes())
    return table.concat(texts, " ")
  end
  --- The buffer line of the row `id`.
  local function line_of(state, id)
    for line = 1, api.nvim_buf_line_count(state.bufnr) do
      local node = state.tree:get_node(line)
      if node and node:get_id() == id then return line end
    end
  end
  local function go_to(state, id)
    api.nvim_set_current_win(state.winid)
    api.nvim_win_set_cursor(state.winid, { assert(line_of(state, id), "no row " .. id), 0 })
  end
  local function selector_off(state)
    return state.enable_source_selector == false and vim.wo[state.winid].winbar == " " .. tree.display_name
  end

  ok(
    "(the first \\ of this Neovim is in a LeetCode tab: neo-tree is not loaded yet)",
    package.loaded["neo-tree"] == nil
  )
  local requests = #lc.requests
  press "\\"
  local menu_view = wait_view()
  ok("\\ in the menu's tab shows the Problems view (so neo-tree found the source as it loaded)", menu_view ~= nil)
  ok("without the source selector, its name in the winbar", selector_off(menu_view), vim.wo[menu_view.winid].winbar)
  local nt_config = require("neo-tree").config
  ok(
    "the source selector still lists Files, Bufs and Git only",
    table.concat(vim.tbl_map(function(s) return s.source end, nt_config.source_selector.sources), " ")
      == "filesystem buffers git_status",
    vim.inspect(nt_config.source_selector.sources)
  )
  ok("close_if_last_window is still on", nt_config.close_if_last_window == true)
  local function winclosed_groups()
    return vim.tbl_map(function(au) return au.group_name end, api.nvim_get_autocmds { event = "WinClosed" })
  end
  local function cleanup_runs_first(when)
    ok(
      "the cleanup's WinClosed runs before neo-tree's (else close_if_last_window acts first on a LeetCode tab), "
        .. when,
      anchor.cleanup_runs_first() and vim.tbl_contains(winclosed_groups(), "NeoTree"),
      vim.inspect(winclosed_groups())
    )
  end
  cleanup_runs_first "with neo-tree loaded after :Leet"

  -------------------------------------------------------------------------------------------- the rows
  ok(
    "the rows: Open in tab order, then files newest first, accepted ones in Solved",
    layout(menu_view)
      == "open: two-sum:python3 longest-substring:cpp; progress: add-two-numbers:python3 median-of-two-sorted-arrays:python3 reverse-integer:cpp; solved: zigzag-conversion:cpp",
    layout(menu_view)
  )
  local function find_line(state, piece)
    for _, line in ipairs(lines(state)) do
      if has(line, piece) then return line end
    end
  end
  for _, text in ipairs(lines(menu_view)) do
    local extension = vim.iter(config.langs):find(function(lang) return text:find("%." .. lang.ft .. "%f[%W]") end)
    ok(("no path and no file extension in %q"):format(text), not has(text, "/") and not extension)
  end
  ok("Solved starts collapsed", find_line(menu_view, "Zigzag") == nil and find_line(menu_view, "Solved") ~= nil)
  ok("no row of the menu's tab has the marker", not find_line(menu_view, require("astroui").get_icon "Selected"))
  --- The highlight groups of the row `id`, in order.
  local function groups_of(state, id)
    local line = assert(line_of(state, id), "no row " .. id)
    local marks = api.nvim_buf_get_extmarks(state.bufnr, -1, { line - 1, 0 }, { line - 1, -1 }, { details = true })
    return table.concat(vim.tbl_map(function(mark) return mark[4].hl_group end, marks), " ")
  end
  ok(
    "an accepted Easy one: the status icon, the language and the title in their colours",
    groups_of(menu_view, open_row(p_two)) == "NeoTreeIndentMarker leetcode_easy leetcode_lang_python3 leetcode_easy",
    groups_of(menu_view, open_row(p_two))
  )
  ok(
    "a Premium-only Hard one: the lock, the title in Hard's colour",
    groups_of(menu_view, "problem:progress:median-of-two-sorted-arrays")
      == "NeoTreeIndentMarker leetcode_medium leetcode_lang_python3 leetcode_hard",
    groups_of(menu_view, "problem:progress:median-of-two-sorted-arrays")
  )
  ok(
    "rows read '<id>. <title>'",
    find_line(menu_view, "1. Two Sum") and find_line(menu_view, "4. Median of Two Sorted Arrays"),
    table.concat(lines(menu_view), "\n")
  )

  --- R in the view, and the wait for the draw (neo-tree marks a state ready when drawn).
  local function refresh(state)
    state._ready = false
    api.nvim_set_current_win(state.winid)
    press "R"
    wait_for("the redraw", function() return state._ready end)
  end
  go_to(menu_view, "group:open")
  press "<CR>"
  ok("<CR> on a group collapses it", not find_line(menu_view, "Two Sum"))
  vim.fn.mkdir(vim.fs.dirname(last_file), "p")
  vim.fn.writefile({
    vim.json.encode {
      version = 1,
      problems = {
        { slug = ADD.title_slug, lang = "python3" },
        { slug = "two-sum", lang = "cpp" },
        { slug = REVERSE.title_slug, lang = "python3" },
      },
    },
  }, last_file)
  refresh(menu_view)
  ok(
    "a record: its problems not open come before the files, in its order and languages",
    layout(menu_view)
      == "open: two-sum:python3 longest-substring:cpp; last: add-two-numbers:python3 reverse-integer:python3; progress: median-of-two-sorted-arrays:python3; solved: zigzag-conversion:cpp",
    layout(menu_view)
  )
  ok("the new group appears expanded", find_line(menu_view, "Add Two Numbers") ~= nil)
  ok("the collapsed group stays collapsed after a redraw", not find_line(menu_view, "Two Sum"))
  go_to(menu_view, "group:open")
  press "<CR>"
  ok("and expands again", find_line(menu_view, "Two Sum") ~= nil)

  local list_text = table.concat(vim.fn.readfile(list_file), "\n")
  assert(vim.uv.fs_rename(list_file, list_file .. ".away"))
  refresh(menu_view)
  ok(
    "without the problem list: a message, ids and slugs from the files, every file in progress",
    has(message_text(menu_view), "Titles and status come with the problem list: home page > Problems > List")
      and find_line(menu_view, "4. median-of-two-sorted-arrays")
      and vim.endswith(layout(menu_view), "progress: median-of-two-sorted-arrays:python3 zigzag-conversion:cpp"),
    table.concat(lines(menu_view), "\n")
  )
  assert(vim.uv.fs_rename(list_file .. ".away", list_file))
  vim.fn.writefile({ list_text:sub(1, 100) }, list_file)
  refresh(menu_view)
  ok(
    "a damaged problem list: a message naming the file and why",
    has(message_text(menu_view), ("The problem list could not be read (%s is not JSON)"):format(list_file)),
    message_text(menu_view)
  )
  local stale = vim.json.decode(list_text)
  stale.username, stale.updated_at = "someone-else", 0
  vim.fn.writefile({ vim.json.encode(stale) }, list_file)
  refresh(menu_view)
  ok("another account's old problem list is shown as it is", find_line(menu_view, "4. Median of Two Sorted Arrays"))
  -- R7: one of another version of leetcode.nvim may have another shape: the plugin fetches it again
  stale.version = "0.0"
  vim.fn.writefile({ vim.json.encode(stale) }, list_file)
  refresh(menu_view)
  ok(
    "a problem list of another version: a message naming the file and why, the rows as without a list",
    has(
      message_text(menu_view),
      ("The problem list could not be read (%s was written by another version of leetcode.nvim)"):format(list_file)
    ) and find_line(menu_view, "4. median-of-two-sorted-arrays"),
    message_text(menu_view)
  )
  -- S5: a record whose slug and language, joined by ":", read the same, is damaged, and the view still draws
  vim.fn.writefile({ [[{"version":1,"problems":[{"slug":"a","lang":"b:c"},{"slug":"a:b","lang":"c"}]}]] }, last_file)
  vim.fn.writefile({ list_text }, list_file)
  refresh(menu_view)
  ok(
    "a record of slugs and languages of other forms: drawn, its message in the Last session group",
    has(message_text(menu_view), "is damaged (problem 1 lacks a slug or language of the expected form)"),
    message_text(menu_view)
  )
  vim.fn.writefile({ "[1]" }, last_file)
  refresh(menu_view)
  ok(
    "a damaged record: its message in the Last session group",
    layout(menu_view):find("; last: ;", 1, true) and has(message_text(menu_view), "is damaged (no JSON object)"),
    layout(menu_view) .. " | " .. message_text(menu_view)
  )
  ok("drawing the view asked LeetCode nothing", #lc.requests == requests, vim.inspect(lc.requests[#lc.requests]))
  vim.fn.delete(last_file)
  refresh(menu_view)

  -------------------------------------------------------------------------------------------- the keys
  local keys = vim.tbl_keys(menu_view.resolved_mappings)
  table.sort(keys)
  ok(
    "the view's keys are exactly its own (else neo-tree's mapping merge changed)",
    table.concat(keys, " ") == "<2-LeftMouse> <Leader>x <S-Tab> <Tab> <cr> <esc> ? R h l q",
    table.concat(keys, " ")
  )
  for lhs, entry in pairs(menu_view.resolved_mappings) do
    ok(lhs .. " names a command of the view", not entry.text:find "<invalid>", entry.text)
  end
  api.nvim_set_current_win(menu_view.winid)
  press "<Tab>"
  vim.wait(50)
  ok("<Tab> keeps the view", view_state() == menu_view and tree_win() == menu_view.winid)
  local visual_tab = vim.fn.maparg("<Tab>", "x", false, true)
  ok("no visual <Tab> in the view", visual_tab.buffer ~= 1, vim.inspect(visual_tab))
  --- The keys which-key lists after `prefix` in the current buffer.
  local function popup(prefix)
    local mode = require("which-key.buf").get { buf = api.nvim_get_current_buf(), mode = "n", update = true }
    local node = mode.tree:find(prefix)
    local found = vim.tbl_map(function(entry) return entry.key end, node and node:children() or {})
    table.sort(found)
    return table.concat(found, " ")
  end
  vim.cmd.wincmd "p"
  vim.cmd.wincmd "p"
  wait_for("which-key on <Leader> in the view", function()
    local map = vim.fn.maparg("<Space>", "n", false, true)
    return map.buffer == 1 and has(map.desc, "which-key-trigger")
  end)
  ok("which-key lists only x after <Leader> in the view", popup "<Space>" == "x", popup "<Space>")

  ---------------------------------------------------------------------------------- in a problem's tab
  api.nvim_set_current_win(p_two.winid)
  press "\\"
  local two_view = wait_view()
  ok("\\ in a problem's tab shows the view, without the selector", selector_off(two_view))
  ok(
    "the marker is on the tab's problem",
    has(find_line(two_view, "Two Sum"), require("astroui").get_icon "Selected"),
    find_line(two_view, "Two Sum")
  )
  press "\\"
  ok("\\ again closes it", tree_win() == nil)
  view.toggle()
  two_view = wait_view()
  refresh(two_view)
  vim.cmd.wincmd "p"
  vim.cmd.wincmd "p"
  vim.wait(50)
  ok("after R and a buffer entered, still no selector", selector_off(two_view), vim.wo[two_view.winid].winbar)
  ok("and the view is still drawn", find_line(two_view, "Two Sum") ~= nil)

  api.nvim_set_current_win(p_longest.winid)
  require("neo-tree.command").execute { action = "show", source = tree.name, selector = false }
  local longest_view = wait_view()
  ok("neo-tree's show leaves the focus in the solution", api.nvim_get_current_win() == p_longest.winid)
  -- (neo-tree hands the focus back in navigate's callback, in case a window was entered)
  local called_back = false
  require("neo-tree.sources.manager").navigate(longest_view, nil, nil, function() called_back = true end)
  wait_for("navigate's callback", function() return called_back end, 1000)
  ok("the source's navigate calls back once drawn", called_back)
  view.toggle()
  ok("(and \\ from the solution closes it)", tree_win() == nil)

  -------------------------------------------------------------------------------------------- <CR>
  api.nvim_set_current_tabpage(menu_tab)
  menu_view = wait_view()
  requests = #lc.requests
  go_to(menu_view, open_row(p_longest))
  press "<CR>"
  ok(
    "<CR> on an open problem of another tab: that tab, its solution's window",
    api.nvim_get_current_tabpage() == p_longest.tabpage and api.nvim_get_current_win() == p_longest.winid
  )
  wait_view()
  ok("the view is shown there, the focus left in the solution", api.nvim_get_current_win() == p_longest.winid)
  ok("asking LeetCode nothing", #lc.requests == requests)

  api.nvim_set_current_tabpage(menu_tab)
  local mark = #notes
  go_to(menu_view, "problem:progress:median-of-two-sorted-arrays")
  press "<CR>"
  ok(
    "<CR> on a Premium-only problem: says so, asks nothing, stays",
    #lc.requests == requests
      and api.nvim_get_current_tabpage() == menu_tab
      and vim.iter(vim.list_slice(notes, mark + 1)):any(
        function(note)
          return note.msg == "4. Median of Two Sorted Arrays: Premium only" and note.level == vim.log.levels.WARN
        end
      ),
    vim.inspect(vim.list_slice(notes, mark + 1))
  )
  go_to(menu_view, "problem:progress:reverse-integer")
  press "<CR>"
  local reverse = vim.iter(plugin.open_problems()):find(function(p) return p.slug == REVERSE.title_slug end)
  ok(
    "<CR> on a problem found on disk opens it as a LeetCode problem, in its file's language",
    reverse and reverse.lang == "cpp" and config.lang == "python3" and api.nvim_get_current_win() == reverse.winid,
    vim.inspect(reverse)
  )
  ok(
    "after one request for it",
    #lc.requests == requests + 1 and stub.slug_asked(lc.requests[#lc.requests]) == REVERSE.title_slug,
    #lc.requests - requests
  )
  local wrong = stub.wrong_directories(base)
  ok("its tab works in LeetCode's directory, and no other tab does", wrong == "", wrong)
  local reverse_view = wait_view()
  ok("the view is shown in its tab, the focus left in the solution", api.nvim_get_current_win() == reverse.winid)
  ok("with the marker on it", has(find_line(reverse_view, "Reverse Integer"), require("astroui").get_icon "Selected"))

  ------------------------------------------------------------------------------------ rows that stay true
  -- R2: a problem open in two languages, the second from leetcode.nvim's own picker (which looks for the problem
  -- open in its default language only)
  local Question = require "leetcode-ui.question"
  local function open_from_picker(listed)
    local before = vim.tbl_map(function(p) return p.tabpage end, plugin.open_problems())
    Question(stub.problem_entry("todo", listed)):mount()
    return assert(
      vim.iter(plugin.open_problems()):find(function(p) return not vim.tbl_contains(before, p.tabpage) end),
      "leetcode.nvim opened no problem"
    )
  end
  local longest_py = open_from_picker(LONGEST)
  ok("(the picker opened it in python3)", longest_py.lang == "python3" and p_longest.lang == "cpp")
  view.toggle()
  local both_view = wait_view()
  ok(
    "R2: a problem open in two languages has a row for each tab, in tab order",
    has(layout(both_view), "open: two-sum:python3 longest-substring:cpp reverse-integer:cpp longest-substring:python3;"),
    layout(both_view)
  )
  ok(
    "R2: the marker is on the row of the view's tab only",
    vim.tbl_get(both_view.tree:get_node(open_row(longest_py)) or {}, "extra", "current")
      and not both_view.tree:get_node(open_row(p_longest)).extra.current,
    table.concat(lines(both_view), "\n")
  )
  api.nvim_set_current_tabpage(menu_tab)
  refresh(menu_view)
  go_to(menu_view, open_row(longest_py))
  press "<CR>"
  ok(
    "R2: <CR> on its second row goes to that tab",
    api.nvim_get_current_win() == longest_py.winid,
    api.nvim_get_current_win()
  )
  wait_view()

  -- R3: :tabclose of a problem's tab typed in the menu's tab enters no buffer there
  api.nvim_set_current_tabpage(menu_tab)
  refresh(menu_view)
  settle()
  local redraw_soon = tree.redraw_soon
  tree.redraw_soon = function() end
  vim.cmd.tabclose(api.nvim_tabpage_get_number(longest_py.tabpage))
  wait_for("leetcode.nvim to forget the problem", function() return not plugin.is_problem_buffer(longest_py.bufnr) end)
  tree.redraw_soon = redraw_soon
  ok("(without the redraw, the closed problem's row stays)", line_of(menu_view, open_row(longest_py)) ~= nil)
  mark = #notes
  go_to(menu_view, open_row(longest_py))
  local close_key = vim.fn.maparg("<Leader>x", "n", false, true)
  local close_ran, close_err = pcall(close_key.callback)
  local redrawn = vim.wait(2000, function() return line_of(menu_view, open_row(longest_py)) == nil end, 10)
  ok(
    "R3: <Leader>x on the row of a problem closed since the view was drawn: no error, the view drawn again",
    close_ran
      and redrawn
      and #vim.tbl_filter(
          function(note) return note.level == vim.log.levels.ERROR end,
          vim.list_slice(notes, mark + 1)
        )
        == 0,
    tostring(close_err)
  )
  local longest_again = open_from_picker(LONGEST)
  api.nvim_set_current_tabpage(menu_tab)
  refresh(menu_view)
  assert(line_of(menu_view, open_row(longest_again)), "no row for the problem opened again")
  settle()
  vim.cmd.tabclose(api.nvim_tabpage_get_number(longest_again.tabpage))
  ok(
    "R3: so closing a problem from another tab draws that tab's view again",
    vim.wait(2000, function() return line_of(menu_view, open_row(longest_again)) == nil end, 10),
    table.concat(lines(menu_view), "\n")
  )
  wait_for(
    "leetcode.nvim to forget the problem",
    function() return not plugin.is_problem_buffer(longest_again.bufnr) end
  )

  -- R6: only the menu's own window makes its tab a LeetCode tab, not a split of it
  api.nvim_set_current_win(assert(plugin.menu_window()))
  vim.cmd "split"
  local menu_split = api.nvim_get_current_win()
  assert(menu_split ~= plugin.menu_window() and api.nvim_win_get_buf(menu_split) == plugin.menu_buffer())
  vim.cmd "close"
  vim.wait(50)
  ok("R6: closing a split of the menu leaves the menu tab's view", view_state(menu_tab) == menu_view)

  ------------------------------------------------------------------------------ outside LeetCode, while it runs
  api.nvim_set_current_tabpage(origin)
  -- (neo-tree asks to change the directory when the file it reveals is outside it)
  local inputs = require "neo-tree.ui.inputs"
  local confirm, asked_to = inputs.confirm, {}
  ---@diagnostic disable-next-line: duplicate-set-field
  inputs.confirm = function(message, ...)
    asked_to[#asked_to + 1] = message
    return confirm(message, ...)
  end
  press "\\"
  wait_for("Files", function()
    local win = tree_win()
    return win
      and vim.b[api.nvim_win_get_buf(win)].neo_tree_source == "filesystem"
      and require("neo-tree.sources.manager").get_state("filesystem")._ready
  end)
  ok(
    "\\ outside LeetCode shows Files, with the source selector",
    has(vim.wo[tree_win()].winbar, "neo-tree.ui.selector"),
    vim.wo[tree_win()].winbar
  )
  ok(
    "in the directory Neovim was in before :Leet, without a question",
    #asked_to == 0 and require("neo-tree.sources.manager").get_state("filesystem").path == base,
    vim.inspect(asked_to)
  )
  settle()
  press "\\"
  ok("and closes it again", tree_win() == nil)
  local second = base .. "/second.txt"
  vim.fn.writefile({ "second" }, second)
  vim.cmd.tabnew(second)
  local outside_tab = api.nvim_get_current_tabpage()
  press "\\"
  wait_for(
    "Files",
    function() return tree_win() ~= nil and require("neo-tree.sources.manager").get_state("filesystem")._ready end
  )
  api.nvim_set_current_win(vim.fn.bufwinid(second))
  local tabs_left = #api.nvim_list_tabpages() - 1
  vim.v.errmsg = ""
  vim.cmd "quit"
  wait_for("neo-tree to close its last window", function() return not api.nvim_tabpage_is_valid(outside_tab) end)
  vim.wait(50)
  ok(
    "a tab [file, Files]: :q in the file closes Files with it, as neo-tree does (close_if_last_window)",
    vim.v.errmsg == ""
      and #api.nvim_list_tabpages() == tabs_left
      and tree_win(origin) == nil
      and #vim.fn.win_findbuf(other) == 1,
    vim.v.errmsg
  )

  ------------------------------------------------------------------------------------------- the cleanup
  -- With a listed buffer modified, neo-tree's close_if_last_window would split it into a tab left with only the
  -- view, or else run q! in whatever tab is current.
  api.nvim_buf_set_lines(other, 0, -1, false, { "changed" })
  local function is_float(win) return api.nvim_win_get_config(win).relative ~= "" end
  local function tiled(tab)
    return vim.tbl_filter(function(win) return not is_float(win) end, api.nvim_tabpage_list_wins(tab))
  end
  local function problem(slug)
    return vim.iter(plugin.open_problems()):find(function(p) return p.slug == slug end)
  end
  local function question_of(p)
    return vim.iter(_G._Lc_state.questions):find(function(q) return q.winid == p.winid end)
  end
  --- The problem `slug` open in its tab as [solution, description, view] or, without `description`, [solution,
  --- view], the solution's window current.
  local function prepare(slug, lang, description)
    local p = problem(slug) or open(slug, lang)
    api.nvim_set_current_win(p.winid)
    local shown = question_of(p).description.winid
    if (shown ~= nil and api.nvim_win_is_valid(shown)) ~= description then vim.cmd "Leet desc" end
    if not view_state(p.tabpage) then
      view.toggle()
      wait_view(p.tabpage)
    end
    api.nvim_set_current_win(p.winid)
    assert(#tiled(p.tabpage) == (description and 3 or 2), slug .. ": not the layout asked for")
    return p
  end
  --- Each tab's windows.
  local function windows()
    local all = {}
    for _, tab in ipairs(api.nvim_list_tabpages()) do
      all[tab] = api.nvim_tabpage_list_wins(tab)
    end
    return all
  end
  --- The wait until leetcode.nvim has dropped the closed problems and run what it scheduled, then the checks every
  --- case shares: the other tabs as they were, the closing tab gone, other.txt modified in one window, no tab with
  --- only trees.
  local function after(case, before, gone, questions)
    wait_for(case .. ": leetcode.nvim to drop the problems", function() return #_G._Lc_state.questions == questions end)
    vim.wait(100)
    ok(case .. ": the closing tab is gone", not vim.iter(gone):any(api.nvim_tabpage_is_valid))
    local changed = {}
    for tab, wins in pairs(before) do
      if not vim.tbl_contains(gone, tab) and not vim.deep_equal(wins, api.nvim_tabpage_list_wins(tab)) then
        changed[#changed + 1] = ("tab %d: %s -> %s"):format(
          tab,
          vim.inspect(wins),
          api.nvim_tabpage_is_valid(tab) and vim.inspect(api.nvim_tabpage_list_wins(tab)) or "gone"
        )
      end
    end
    ok(case .. ": every other tab has the windows it had", #changed == 0, table.concat(changed, "\n"))
    ok(
      case .. ": other.txt is still modified, in one window",
      api.nvim_buf_is_valid(other) and vim.bo[other].modified and #vim.fn.win_findbuf(other) == 1,
      vim.inspect(vim.fn.win_findbuf(other))
    )
    local only_trees = vim.tbl_filter(function(tab)
      return vim.iter(tiled(tab)):all(function(win) return vim.bo[api.nvim_win_get_buf(win)].filetype == "neo-tree" end)
    end, api.nvim_list_tabpages())
    ok(case .. ": no tab holds only a tree", #only_trees == 0, vim.inspect(only_trees))
  end
  --- The view's <Leader>x on the row `id` of the view of `tab`.
  local function close_from_view(tab, id)
    local state = assert(view_state(tab))
    go_to(state, id)
    local key = vim.fn.maparg("<Leader>x", "n", false, true)
    assert(key.buffer == 1 and key.callback, "no <Leader>x in the view")
    key.callback()
    return state
  end
  local function errors_since(mark_at)
    return vim.tbl_filter(
      function(note) return note.level == vim.log.levels.ERROR end,
      vim.list_slice(notes, mark_at + 1)
    )
  end

  -- c1: from the menu tab's view, <Leader>x on the row of a problem whose tab shows its description and view
  local c1 = prepare("two-sum", "python3", true)
  local open_count = #_G._Lc_state.questions
  api.nvim_set_current_tabpage(menu_tab)
  local before = windows()
  menu_view = close_from_view(menu_tab, open_row(c1))
  after("c1", before, { c1.tabpage }, open_count - 1)
  ok(
    "c1: the menu's view is drawn without the row",
    not layout(menu_view):find("open: two-sum", 1, true),
    layout(menu_view)
  )

  -- c2: the same, that tab [solution, view]
  local c2 = prepare(LONGEST.title_slug, "cpp", false)
  api.nvim_set_current_tabpage(menu_tab)
  before = windows()
  close_from_view(menu_tab, open_row(c2))
  after("c2", before, { c2.tabpage }, open_count - 2)

  -- c3: from a problem's own view, <Leader>x on its own row, [solution, view]
  local c3 = prepare(REVERSE.title_slug, "cpp", false)
  before = windows()
  mark = #notes
  close_from_view(c3.tabpage, open_row(c3))
  after("c3", before, { c3.tabpage }, open_count - 3)
  ok("c3: no error", #errors_since(mark) == 0, vim.inspect(errors_since(mark)))

  -- b1: [solution, description, view], <Leader>x in the solution
  local b1 = prepare("two-sum", "python3", true)
  before = windows()
  local key = vim.fn.maparg("<Leader>x", "n", false, true)
  assert(key.buffer == 1 and key.callback, "no <Leader>x in the solution")
  key.callback()
  after("b1", before, { b1.tabpage }, open_count - 3)

  -- b2: [solution, view], :q in the solution
  local b2 = prepare(LONGEST.title_slug, "cpp", false)
  before = windows()
  mark = #notes
  vim.v.errmsg = ""
  vim.cmd "quit"
  after("b2", before, { b2.tabpage }, open_count - 3)
  ok("b2: no error", vim.v.errmsg == "" and #errors_since(mark) == 0, vim.v.errmsg)

  -- b3: [solution, view], <C-w>c in the solution: the stated cost, E855
  local b3 = prepare(LONGEST.title_slug, "cpp", false)
  before = windows()
  local closed, why = pcall(vim.cmd.close)
  after("b3", before, { b3.tabpage }, open_count - 3)
  ok("b3: :close ends in E855 (the cost section 9 states)", not closed and has(why, "E855"), tostring(why))

  -- b4: [solution, description, view], :tabclose of that tab from another
  local b4 = prepare(REVERSE.title_slug, "cpp", true)
  api.nvim_set_current_tabpage(menu_tab)
  before = windows()
  vim.cmd.tabclose(api.nvim_tabpage_get_number(b4.tabpage))
  after("b4", before, { b4.tabpage }, open_count - 3)

  -- a2, a1: the view in the menu's tab and in two problems' tabs, one [solution, description, view], one
  -- [solution, view]; LeetCode left from the latter with :Leet exit, then (after :Leet again) through the menu's Exit
  local function exit_case(case, leave)
    api.nvim_set_current_tabpage(menu_tab)
    if not view_state(menu_tab) then
      press "\\"
      wait_view(menu_tab)
    end
    local with_description = prepare("two-sum", "python3", true)
    local bare = prepare(REVERSE.title_slug, "cpp", false)
    before = windows()
    leave()
    after(case, before, { menu_tab, with_description.tabpage, bare.tabpage }, 0)
    ok(
      case .. ": only the tab :Leet was typed in is left",
      #api.nvim_list_tabpages() == 1 and api.nvim_get_current_tabpage() == origin
    )
    ok(
      case .. ": no tree anywhere",
      tree_win(origin) == nil,
      vim.inspect(
        vim.tbl_map(
          function(win) return api.nvim_buf_get_name(api.nvim_win_get_buf(win)) end,
          api.nvim_tabpage_list_wins(origin)
        )
      )
    )
  end
  exit_case("a2", function() vim.cmd "Leet exit" end)
  vim.cmd "Leet"
  wait_for("the sign-in", plugin.signed_in)
  cleanup_runs_first "with neo-tree loaded before :Leet"
  menu_tab = api.nvim_get_current_tabpage()
  exit_case("a1", function()
    api.nvim_set_current_tabpage(menu_tab)
    api.nvim_set_current_win(vim.fn.bufwinid(plugin.menu_buffer()))
    local exit_key = vim.fn.maparg("qa", "n", false, true)
    assert(
      exit_key.buffer == 1 and exit_key.callback,
      "no Exit in the menu: "
        .. vim.bo.filetype
        .. " "
        .. api.nvim_buf_get_name(0)
        .. " "
        .. vim.inspect(api.nvim_buf_get_lines(0, 0, 40, false))
    )
    exit_key.callback()
  end)
  ok("Neovim runs, other.txt is still there", api.nvim_buf_is_valid(other) and vim.bo[other].modified)
  vim.bo[other].modified = false

  ------------------------------------------------------------------------------- after a configuration reload
  -- R4: :AstroReload makes the cleanup's autocommands again (with clear = true), after neo-tree's: as it does
  vim.cmd "Leet"
  wait_for("the sign-in", plugin.signed_in)
  local group = require("user.leetcode.localrun.anchor").AUGROUP
  local remade = api.nvim_get_autocmds { group = group }
  api.nvim_create_augroup(group, { clear = true })
  for _, au in ipairs(remade) do
    api.nvim_create_autocmd(au.event, { group = group, desc = au.desc, callback = au.callback })
  end
  ok(
    "R4: (the cleanup's WinClosed now runs after neo-tree's)",
    not anchor.cleanup_runs_first(),
    vim.inspect(winclosed_groups())
  )
  mark = #notes
  press "\\"
  vim.wait(200)
  ok(
    "R4: \\ in a LeetCode tab then refuses the view, saying to restart Neovim",
    tree_win() == nil
      and vim
        .iter(vim.list_slice(notes, mark + 1))
        :any(function(note) return has(note.msg, "Restart Neovim") and note.level == vim.log.levels.WARN end),
    vim.inspect(vim.list_slice(notes, mark + 1))
  )
  vim.cmd "Leet exit"
  wait_for("LeetCode to close", function() return plugin.tab_kind(0) == nil and #api.nvim_list_tabpages() == 1 end)

  local texts = vim.list_extend({ stub.messages() }, vim.tbl_map(function(note) return note.msg end, notes))
  ok("no notification or message holds a secret", not stub.leaked(texts), stub.leaked(texts))
  ok("no curl was started", #lc.curl_jobs == 0)
  ok("nothing raised as LeetCode answered", #lc.callback_errors == 0, table.concat(lc.callback_errors, "\n"))
end, debug.traceback)

vim.fn.delete(base, "rf")
ending = true
harness.finish(run, err)
