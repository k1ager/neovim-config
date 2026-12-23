-- The only place that touches leetcode.nvim's internals: for the sign-in from the browser
-- (lua/user/leetcode/init.lua) a :Leet subcommand, its cookie file, its check of a session with LeetCode, its menu
-- and its signed-in state; buttons on its menu's pages; how it starts (always in a tab of its own) and the guards
-- on its requests, on the problems they fetch and on its wait for a verdict; where its menu, buffers, tabs and problems are and how it names
-- solution files; its problem-list cache, opening a problem as its picker does, how its picker shows problems
-- (icons, colours), a hook before it closes its problems as it is left, a problem's console, which the testcase
-- panel replaces (lua/user/leetcode/panel/), and for the views of a problem (lua/user/leetcode/pane/) its
-- description's window, the solution's code section and its GraphQL requests. Each replaced function is checked as it is installed, and
-- has a test that fails when the plugin stops calling it. None of these is the plugin's API: after an update of
-- the plugin, run tests/run.sh with the tests of UPDATE_TESTS. Its modules are required only inside functions:
-- they capture the configuration when first required and fail before :Leet has started.
local errors = require "user.leetcode.errors"
local json_file = require "user.json_file"

local M = {}

--- The tests to run (tests/run.sh) before keeping an update of leetcode.nvim: the ones that fail when a part of
--- the plugin used here has changed.
M.UPDATE_TESTS = "leetcode leetcode_problem leetcode_exit leetcode_python leetcode_resume leetcode_tree "
  .. "leetcode_panel leetcode_views leetcode_localrun leetcode_debug"

--- How long, in seconds, curl may take over a run, a submission or a check of their verdict before it gives up
--- (exit 28), instead of leaving the runner busy for as long as a connection hangs.
M.REQUEST_MAX_S = 30

--- How long, in seconds, LeetCode is asked for the verdict of a run or submission it has taken. After that the
--- wait ends as a failed request does, instead of leaving the runner busy for as long as LeetCode names none.
M.VERDICT_MAX_S = 60

-- leetcode.nvim caches the cookie file by its modification time in whole seconds (lua/leetcode/cache/cookie.lua,
-- Cookie.get): a second store within the same second would leave the plugin sending the first cookie. Stores at
-- least this far apart fall in different seconds. Within one sign-in attempt that holds; a paste, or a cancel
-- and a quick new attempt, can still store within the same second (rare).
M.MIN_STORE_INTERVAL_MS = 1000

-- The label of leetcode.nvim's own button for a pasted cookie, which messages point to.
M.COOKIE_BUTTON = "Sign in (By Cookie)"

local PRIVATE = 384 -- 0600

-- The buttons add_button made, by page and key: the menu's pages live as long as Neovim, and add_button runs per
-- :Leet.
local added_buttons = {} ---@type table<string, table<string, table>>

local function changed_text(what)
  return ("leetcode.nvim changed: %s (lua/user/leetcode/plugin.lua; run tests/run.sh %s)"):format(what, M.UPDATE_TESTS)
end
local function changed(what) error(changed_text(what), 0) end

--- Whether leetcode.nvim has been loaded (by the first :Leet). Asking loads nothing: requiring one of its modules
--- would make lazy.nvim load it.
---@return boolean
function M.loaded() return package.loaded["leetcode.config"] ~= nil end

-- leetcode.nvim's global state: its menu and its open problems.
local function state()
  local lc_state = _G._Lc_state
  if type(lc_state) ~= "table" or type(lc_state.questions) ~= "table" then
    changed "it keeps no state in _G._Lc_state (menu, questions)"
  end
  return lc_state
end

-- The open problems and their tab pages, in the order leetcode.nvim opened them.
local function question_tabs()
  local utils = require "leetcode.utils"
  if type(utils.question_tabs) ~= "function" then changed "it has no list of problem tabs (utils.question_tabs)" end
  return utils.question_tabs()
end

--- The filetype of leetcode.nvim's own buffers (menu, description, console, info and its other popups). Only
--- once loaded.
---@return string
function M.filetype()
  local name = require("leetcode.config").name
  if type(name) ~= "string" then changed "its buffers have no filetype of their own (config.name)" end
  return name
end

--- The menu's buffer, while it exists.
---@return integer?
function M.menu_buffer()
  if not M.loaded() then return nil end
  local menu = state().menu
  local buf = menu and menu.bufnr
  if buf and vim.api.nvim_buf_is_valid(buf) then return buf end
end

--- The menu's own window, while it exists: the one leetcode.nvim opened it in, not a split of it the user made.
---@return integer?
function M.menu_window()
  if not M.loaded() then return nil end
  local menu = state().menu
  local win = menu and menu.winid
  if win and vim.api.nvim_win_is_valid(win) then return win end
end

--- What `tabpage` (0: the current one) is to leetcode.nvim: "menu", "problem", or nil for a tab of its own.
---@param tabpage integer
---@return "menu"|"problem"|nil
function M.tab_kind(tabpage)
  if not M.loaded() then return nil end
  if tabpage == 0 then tabpage = vim.api.nvim_get_current_tabpage() end
  local win = M.menu_window()
  if win and vim.api.nvim_win_get_tabpage(win) == tabpage then return "menu" end
  for _, tab in ipairs(question_tabs()) do
    if tab.tabpage == tabpage then return "problem" end
  end
end

-- The forms below spell their letters out: %w follows the C locale, which Neovim takes from the environment.

--- Whether `text` has the form of a LeetCode problem's title slug ("two-sum"): letters, digits and "-", at most
--- 100 bytes. A slug goes into file names, commands and messages: nothing of another form is taken as one.
---@param text any
---@return boolean
function M.is_slug(text) return type(text) == "string" and #text <= 100 and text:match "^[0-9A-Za-z%-]+$" ~= nil end

--- Whether `text` has the form of a name of a leetcode.nvim language ("python3", "golang"): letters, digits and
--- "_", at most 32 bytes.
---@param text any
---@return boolean
function M.is_language_name(text) return type(text) == "string" and #text <= 32 and text:match "^[0-9A-Za-z_]+$" ~= nil end

-- leetcode.nvim's languages: { slug = "python3", ft = "py", alt = <a second name for the extension>?, ... }[].
local function languages()
  local langs = require("leetcode.config").langs
  if type(langs) ~= "table" then changed "it has no language list (config.langs)" end
  return langs
end

--- The problem and language of the solution file leetcode.nvim names `name`, or nil for another name. The
--- inverse of lua/leetcode-ui/question.lua, Question:path: "<frontend id>.<slug>[.<alt>].<ext>", where the
--- extension and the alt name the language. Requires leetcode.nvim's language list: lazy.nvim loads the plugin,
--- without starting it, if :Leet has not.
--- A legacy name, "<id>.<slug>-<language>.<ext>", which leetcode.nvim still reads when such a file exists, has no
--- true inverse: it reads as the form above, with "-<language>" in the slug, and the language is the one without
--- an alt for that extension. Both can be wrong: "1.two-sum-python.py" (Python 2) gives the slug "two-sum-python"
--- and python3. For such a name the slug and `lang` are guesses, and a caller that acts on `lang` must treat them
--- as such.
---@param name string a file name, without its directory
---@return { id: string, slug: string, lang: string }?
function M.parse_solution_name(name)
  local id, middle, ext = name:match "^([^.]+)%.(.-)%.([^.]+)$"
  if not id then return nil end
  local slug, alt = middle:match "^(.*)%.([^.]+)$"
  slug = slug or middle
  local found
  for _, lang in ipairs(languages()) do
    if lang.ft == ext and lang.alt == alt then
      if found then
        changed(("two of its languages name their files *.%s%s"):format(alt and (alt .. ".") or "", ext))
      end
      found = lang
    end
  end
  if not found or slug == "" then return nil end
  return { id = id, slug = slug, lang = found.slug }
end

---@class user.leetcode.OpenProblem
---@field slug string the problem's title slug
---@field lang string the language of its solution, as leetcode.nvim names languages ("python3")
---@field link string its page on the website
---@field frontend_id string its number on the website ("1")
---@field title string
---@field difficulty string "Easy", "Medium" or "Hard"
---@field tabpage integer
---@field winid integer the solution's window
---@field bufnr integer the solution's buffer

--- The problems open in leetcode.nvim, in the order of their tabs (none before the first :Leet).
---@return user.leetcode.OpenProblem[]
function M.open_problems()
  if not M.loaded() then return {} end
  local problems = {}
  for _, tab in ipairs(question_tabs()) do
    local q = tab.question
    local fetched = type(q.q) == "table" and q.q or {}
    local problem = {
      slug = fetched.title_slug,
      lang = q.lang,
      link = type(q.cache) == "table" and q.cache.link or nil,
      frontend_id = fetched.frontend_id,
      title = fetched.title,
      difficulty = fetched.difficulty,
      tabpage = tab.tabpage,
      winid = q.winid,
      bufnr = q.bufnr,
    }
    for _, field in ipairs { "slug", "lang", "link", "frontend_id", "title", "difficulty" } do
      if type(problem[field]) ~= "string" then
        changed "its problems lack a slug, language, link, id, title or difficulty (question.q.title_slug, question.lang, question.cache.link, question.q.frontend_id, .title, .difficulty)"
      end
    end
    problems[#problems + 1] = problem
  end
  table.sort(
    problems,
    function(a, b) return vim.api.nvim_tabpage_get_number(a.tabpage) < vim.api.nvim_tabpage_get_number(b.tabpage) end
  )
  return problems
end

--- Whether `buf` is the solution buffer of a problem open in leetcode.nvim, which the plugin deletes, edits and all,
--- when the problem's window closes (lua/leetcode-ui/question.lua, _unmount). The buffer of a language left by
--- :Leet lang is not: it stays loaded. Unlike open_problems, it holds until the plugin has forgotten the problem,
--- after its window has closed.
---@param buf integer
---@return boolean
function M.is_problem_buffer(buf)
  if not M.loaded() then return false end
  return vim.iter(state().questions):any(function(q) return q.bufnr == buf end)
end

------------------------------------------------------------------------------------------- opening problems

local problem_list_read -- the last problem list read: { path, sec, nsec, size, list }

-- Whether `entry` has the fields of a problem-list entry that this config reads (lua/leetcode/api/utils.lua,
-- normalize_problems makes them). The id is the website's frontend_question_id, which may come as a number.
local function is_list_entry(entry)
  return type(entry) == "table"
    and type(entry.title_slug) == "string"
    and type(entry.paid_only) == "boolean"
    and (type(entry.frontend_id) == "string" or type(entry.frontend_id) == "number")
    and type(entry.title) == "string"
    and type(entry.difficulty) == "string"
    and type(entry.status) == "string"
end

--- The largest problem-list cache problem_list reads. The plugin writes about 1.2 MB for 3,500 problems; the limit
--- only keeps a file that is no such cache from being read whole.
M.PROBLEM_LIST_MAX_BYTES = 32 * 1024 * 1024

--- The problems of leetcode.nvim's problem-list cache, by title slug: the entries its picker opens problems from
--- (`title`, `paid_only`, `status` "ac", "notac" or "todo", `difficulty`, `frontend_id`, a string or a number,
--- `link`, ...). Read from the cache file only, never
--- asked of LeetCode: the plugin's own reader (lua/leetcode/cache/problemlist.lua, read) fetches the whole list
--- when the file is missing, old or another account's. Read again only when the file has changed. Returns nil
--- without a reason when there is no file, nil and why (naming the file) when it cannot be read (the plugin
--- writes it in place, so a read can meet half a file), is no regular file, is larger than
--- PROBLEM_LIST_MAX_BYTES or was written by another version of leetcode.nvim. Only once :Leet has started. The
--- tables are shared between calls: a caller must not change them.
---@return { by_slug: table<string, table> }? list
---@return string? reason
function M.problem_list()
  local config = require "leetcode.config"
  if not config.storage.cache then error("leetcode.nvim has not started: its cache directory is not set", 0) end
  if type(config.version) ~= "string" then changed "it has no version to mark its caches with (config.version)" end
  -- (as lua/leetcode/cache/problemlist.lua names it)
  local path = config.storage.cache:joinpath(("problemlist%s"):format(config.is_cn and "_cn" or "")).filename
  local stat, stat_err, stat_code = vim.uv.fs_stat(path)
  if not stat then
    if stat_code == "ENOENT" then return nil end
    return nil, stat_err
  end
  local last = problem_list_read
  if
    last
    and last.path == path
    and last.sec == stat.mtime.sec
    and last.nsec == stat.mtime.nsec
    and last.size == stat.size
  then
    return last.list
  end
  local text, unreadable = json_file.read_text(path, M.PROBLEM_LIST_MAX_BYTES)
  -- (without a reason when it is gone since the stat)
  if not text then return nil, unreadable end
  local decoded, cache = pcall(vim.json.decode, text)
  if not decoded then return nil, ("%s is not JSON"):format(path) end
  -- The plugin fetches the list again for a cache of another version (lua/leetcode/cache/problemlist.lua, read):
  -- such a file is merely old, and its shape may be another.
  if type(cache) == "table" and cache.version ~= config.version then
    return nil, ("%s was written by another version of leetcode.nvim"):format(path)
  end
  local entries = type(cache) == "table" and cache.data
  if type(entries) ~= "table" or not vim.islist(entries) then
    changed "its problem-list cache is no { data = <list> } (lua/leetcode/cache/problemlist.lua)"
  end
  local by_slug = {}
  for _, entry in ipairs(entries) do
    if not is_list_entry(entry) then
      changed "the entries of its problem-list cache lack title_slug, paid_only, frontend_id, title, difficulty or status"
    end
    by_slug[entry.title_slug] = entry
  end
  local list = { by_slug = by_slug }
  problem_list_read = { path = path, sec = stat.mtime.sec, nsec = stat.mtime.nsec, size = stat.size, list = list }
  return list
end

--- Why open_problem refused a problem, or why it failed.
M.REASONS = {
  signed_out = "sign in to LeetCode first (home page)",
  not_listed = "not in the problem list: update it from the home page, Cache > Update",
  premium = "Premium only",
  picker = "choose a language in the picker",
  raised = "leetcode.nvim failed while opening it",
  request = "the request to LeetCode failed, or its answer was refused (see the messages above)",
}

---@class user.leetcode.SolutionFile
---@field name string the file's name
---@field path string
---@field frontend_id string the problem's number, from the name
---@field slug string the problem's title slug, from the name
---@field lang string the solution's language, from the name
---@field mtime number when it was last changed, in seconds

--- The solution files in leetcode.nvim's storage directory, read from their names (parse_solution_name: a legacy
--- name gives guesses), in no particular order. Only while leetcode.nvim runs.
---@return user.leetcode.SolutionFile[]
function M.solution_files()
  local home = require("leetcode.config").storage.home:absolute()
  local files = {}
  for name, kind in vim.fs.dir(home) do
    local parsed = kind == "file" and M.parse_solution_name(name)
    local path = home .. "/" .. name
    local stat, stat_err, stat_code
    if parsed then
      stat, stat_err, stat_code = vim.uv.fs_stat(path)
    end
    -- (a file deleted since the directory was read is simply gone)
    if parsed and not stat and stat_code ~= "ENOENT" then error(stat_err, 0) end
    if stat then
      files[#files + 1] = {
        name = name,
        path = path,
        frontend_id = parsed.id,
        slug = parsed.slug,
        lang = parsed.lang,
        mtime = stat.mtime.sec + stat.mtime.nsec / 1e9,
      }
    end
  end
  return files
end

-- The names of the solution files of `slug`, as a set.
local function solution_names(slug)
  local names = {}
  for _, file in ipairs(M.solution_files()) do
    if file.slug == slug then names[file.name] = true end
  end
  return names
end

local function as_set(list)
  local set = {}
  for _, item in ipairs(list) do
    set[item] = true
  end
  return set
end

-- Undoes what a mount of `slug` that failed partway left, `before` being how things were before it: each tab
-- made since that holds no problem the plugin registered (lua/leetcode-ui/question.lua, create_buffer opens it
-- with `$tabe` before the description is built), the buffers made since that it showed, unmodified, and the
-- solution files of `slug` made since (Question:path writes one) that no buffer holds. Then goes back to the
-- window that was current.
local function undo_partial_mount(slug, before)
  local registered = {}
  for _, tab in ipairs(question_tabs()) do
    registered[tab.tabpage] = true
  end
  local shown = {}
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if not before.tabs[tab] and not registered[tab] then
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if vim.api.nvim_win_is_valid(win) then
          shown[vim.api.nvim_win_get_buf(win)] = true
          vim.api.nvim_win_close(win, true)
        end
      end
    end
  end
  for buf in pairs(shown) do
    local unused = vim.api.nvim_buf_is_valid(buf) and #vim.fn.win_findbuf(buf) == 0
    if unused and not before.bufs[buf] and not vim.bo[buf].modified then vim.api.nvim_buf_delete(buf, {}) end
  end
  for _, file in ipairs(M.solution_files()) do
    if file.slug == slug and not before.files[file.name] and vim.fn.bufexists(file.path) == 0 then
      assert(vim.uv.fs_unlink(file.path))
    end
  end
  if vim.api.nvim_win_is_valid(before.win) then vim.api.nvim_set_current_win(before.win) end
end

--- Opens the problem `slug` in leetcode.nvim as its picker does (description, console), with its solution in
--- `lang` (leetcode.nvim's name of a language, "python3"); or goes to it when it is open already, in any language
--- (in `lang` when it is open in that). The outcome:
--- - "opened": it is open, and its solution's window is current;
--- - "refused" and why, when nothing was asked of LeetCode: not signed in, not in the problem-list cache (or that
---   cannot be read), Premium only, or a language leetcode.nvim does not have;
--- - "failed" and why, after its request to LeetCode: the request failed or was refused, or the answer names the
---   problem in a form that is not opened (leetcode.nvim or the guards have said so, with the guards' fixed
---   texts), or leetcode.nvim raised while opening the problem; whatever it had opened of the problem is closed
---   again, a solution file it made for it deleted, and the window that was current is current again;
--- - "picker": leetcode.nvim has no template in `lang` and asks for another language in its picker, which opens
---   the problem once answered.
--- A reason is one of M.REASONS, or names the language or the cache file: never an error's text, which can
--- quote the Cookie header. Blocks Neovim while LeetCode answers (the plugin fetches the problem synchronously).
--- Only while leetcode.nvim runs.
---@param slug string
---@param lang string
---@return "opened"|"refused"|"failed"|"picker" outcome
---@return string? reason
function M.open_problem(slug, lang)
  local open = M.open_problems()
  local found = vim.iter(open):find(function(problem) return problem.slug == slug and problem.lang == lang end)
    or vim.iter(open):find(function(problem) return problem.slug == slug end)
  if found then
    vim.api.nvim_set_current_win(found.winid)
    return "opened"
  end
  if not M.signed_in() then return "refused", M.REASONS.signed_out end
  local list, unreadable = M.problem_list()
  local item = list and list.by_slug[slug]
  if unreadable then
    return "refused",
      ("the problem list could not be read (%s): update it from the home page, Cache > Update"):format(unreadable)
  end
  if not item then return "refused", M.REASONS.not_listed end
  local config = require "leetcode.config"
  if item.paid_only and not config.auth.is_premium then return "refused", M.REASONS.premium end
  if not vim.iter(languages()):any(function(language) return language.slug == lang end) then
    return "refused", ("unknown language %s"):format(lang)
  end

  local Question = require "leetcode-ui.question"
  local before = {
    tabs = as_set(vim.api.nvim_list_tabpages()),
    bufs = as_set(vim.api.nvim_list_bufs()),
    files = solution_names(slug),
    win = vim.api.nvim_get_current_win(),
  }
  -- (a copy: the plugin keeps the entry in the problem as its `cache`, and the list's tables are shared)
  local q = Question(vim.deepcopy(item))
  if type(q.cache) ~= "table" or q.lang ~= config.lang or type(q.mount) ~= "function" then
    changed "a Question no longer takes its language from q.lang (set before mount) or its entry as q.cache"
  end
  q.lang = lang
  local mounted = pcall(q.mount, q)
  local now = vim.iter(M.open_problems()):find(function(problem) return problem.slug == slug end)
  if now then
    if now.lang ~= lang then changed "a Question no longer opens in the language set in q.lang before mount" end
    return "opened"
  end
  local new_tab = vim.iter(vim.api.nvim_list_tabpages()):any(function(tab) return not before.tabs[tab] end)
  if mounted and q.q ~= nil and not new_tab then return "picker", M.REASONS.picker end
  undo_partial_mount(slug, before)
  return "failed", mounted and M.REASONS.request or M.REASONS.raised
end

------------------------------------------------------------------------------------------------ how problems look
-- As leetcode.nvim's problem picker shows them (lua/leetcode/picker/question/init.lua). Only once :Leet has
-- started: the highlight groups come with its theme.

--- The icon and highlight group leetcode.nvim shows for a problem's status ("ac", "notac", "todo", or nil when
--- unknown): a lock (open, with Premium) for a Premium-only problem, else the status's own icon; " " and no group
--- when there is none.
---@param status string?
---@param paid_only boolean?
---@return string icon
---@return string? hl
function M.status_display(status, paid_only)
  local icons = require("leetcode.config").icons
  local hl = type(icons) == "table" and icons.hl
  if type(hl) ~= "table" or type(hl.status) ~= "table" or type(hl.lock) ~= "table" or type(hl.unlock) ~= "table" then
    changed "it has no status icons (config.icons.hl.status, .lock, .unlock)"
  end
  local shown
  if paid_only then
    shown = require("leetcode.config").auth.is_premium and hl.unlock or hl.lock
  else
    shown = status and hl.status[status]
  end
  if not shown then return " " end
  return shown[1], shown[2]
end

--- The icon and highlight group of leetcode.nvim's language `lang` ("python3"); " " and no group for a language
--- it does not have.
---@param lang string
---@return string icon
---@return string? hl
function M.language_display(lang)
  local language = vim.iter(languages()):find(function(candidate) return candidate.slug == lang end)
  if not language then return " " end
  if type(language.icon) ~= "string" then changed "its languages have no icon (config.langs[i].icon)" end
  return language.icon, language.hl
end

--- leetcode.nvim's highlight group of the difficulty `difficulty` ("Easy", "Medium", "Hard"), or nil.
---@param difficulty string
---@return string?
function M.difficulty_hl(difficulty)
  local ui_utils = require "leetcode-ui.utils"
  if type(ui_utils.diff_to_hl) ~= "function" then
    changed "it has no colour per difficulty (leetcode-ui.utils.diff_to_hl)"
  end
  local hl = ui_utils.diff_to_hl(difficulty)
  return hl ~= "" and hl or nil
end

---------------------------------------------------------------------------------------- a problem's console
-- leetcode.nvim keeps a problem's testcases and results in its console, a float (lua/leetcode-ui/layout/console.lua).
-- install_console puts an object of ours in its place, through which the plugin's own commands, runner and
-- requests reach the testcase panel. All that the plugin does with a problem's console, which
-- tests/leetcode_panel.lua checks against the plugin's source:
--   q.console:toggle()                      :Leet console
--   q.console:run(submit)                   :Leet run and :Leet submit
--   q.console.testcase:content()            the testcases of a run, as its request is built
--   q.console.testcase:snapshot(id, res)    LeetCode took the request
--   q.console.result:clear()                the same
--   q.console.result:handle(item)           a verdict
--   q.console:unmount()                     the problem closes

---@class user.leetcode.Problem a problem open in leetcode.nvim
---@field slug string its title slug
---@field winid integer the solution's window
---@field examples string[] LeetCode's example testcases, each one case's lines joined by newlines
---@field meta any its decoded metadata (what it takes, and the names), or what the plugin has in its place

---@class user.leetcode.ConsoleHandlers what a problem's console does
---@field run fun(submit: boolean) :Leet run (false) and :Leet submit (true)
---@field toggle fun() :Leet console
---@field close fun() the problem closes; nothing is called after it
---@field sent_text fun(): string the testcases of the run that is being sent, as LeetCode takes them
---@field accepted fun() LeetCode took the run or submission, and judges it
---@field progress fun(state: "pending"|"judging"|nil, failure: string?) how far LeetCode is; or, without a state, why there will be no verdict (a fixed text)
---@field result fun(item: table) LeetCode's verdict, as decoded from its answer

-- By console of ours: its handlers, until its problem has closed.
local consoles = setmetatable({}, { __mode = "k" }) ---@type table<table, user.leetcode.ConsoleHandlers|false>
-- By problem: the plugin's object for it.
local questions = setmetatable({}, { __mode = "k" }) ---@type table<user.leetcode.Problem, table>
-- By the plugin's object of a problem: what to call when the plugin sends a run or submission of it.
local on_sent = setmetatable({}, { __mode = "k" }) ---@type table<table, fun()>
local interpreter_wrapped = false

-- A table that has `fields` and raises on any other: a use of the console that this file does not know.
local function strict(name, fields)
  return setmetatable(fields, {
    __index = function(_, key) changed(("it uses %s.%s, which the testcase panel does not have"):format(name, key)) end,
  })
end

-- Calls a handler of the panel from one of the plugin's callbacks. A handler that raised there would end the
-- callback early: before the first check of a verdict, that leaves the runner busy until Neovim restarts.
local function call_panel(handler, ...)
  local ran, err = xpcall(handler, debug.traceback, ...)
  if not ran then vim.notify(("LeetCode: the testcase panel failed: %s"):format(err), vim.log.levels.ERROR) end
end

-- What leetcode.nvim's ResultPopup:handle did besides drawing (lua/leetcode-ui/popup/console/result.lua): a
-- submission's verdict marks the problem solved or tried in the problem list, and an accepted one updates the
-- streak.
local function record_submission(slug, item)
  if type(item._) ~= "table" then changed "a verdict has no notes of the plugin's (item._)" end
  if not item._.submission then return end
  local problemlist = require "leetcode.cache.problemlist"
  local stats = require("leetcode.config").stats
  if
    type(problemlist.change_status) ~= "function"
    or type(stats) ~= "table"
    or type(stats.update_streak) ~= "function"
  then
    changed "it no longer records a submission with cache.problemlist.change_status and config.stats.update_streak"
  end
  local status = item.status_code == 10 and "ac" or "notac"
  problemlist.change_status(slug, status)
  if status == "ac" then stats.update_streak() end
end

local STATES = { PENDING = "pending", STARTED = "judging" }

-- interpreter.run with the panel told what the console is not: that the plugin sends the run, LeetCode's states
-- while it judges, and a failure before a verdict (the plugin's runner shows those only in its spinner).
local function watched_run(run)
  return function(submit, q, body, callback, ...)
    if on_sent[q] then on_sent[q]() end
    local handlers = type(q) == "table" and consoles[q.console]
    if not handlers then return run(submit, q, body, callback, ...) end
    return run(submit, q, body, function(item, judging, err, ...)
      callback(item, judging, err, ...)
      -- (a verdict has reached the console already, through result.handle)
      if item or not consoles[q.console] then return end
      if err then
        call_panel(handlers.progress, nil, type(err) == "table" and type(err.msg) == "string" and err.msg or "")
      elseif STATES[judging] then
        call_panel(handlers.progress, STATES[judging])
      end
    end, ...)
  end
end

local function wrap_interpreter()
  if interpreter_wrapped then return end
  local interpreter = require "leetcode.api.interpreter"
  if type(interpreter.run) ~= "function" then changed "it no longer sends code with leetcode.api.interpreter.run" end
  -- (the runner calls it through the module's table: lua/leetcode/runner/init.lua, Runner.handle)
  interpreter.run = watched_run(interpreter.run)
  interpreter_wrapped = true
end

--- The problem `q` (leetcode.nvim's object, as its `question_enter` hook gets it).
---@param q table
---@return user.leetcode.Problem
function M.problem_of(q)
  local fetched = type(q) == "table" and type(q.q) == "table" and q.q or {}
  local examples = fetched.testcase_list
  if
    not M.is_slug(fetched.title_slug)
    or type(q.winid) ~= "number"
    or type(examples) ~= "table"
    or not vim.iter(examples):all(function(example) return type(example) == "string" end)
  then
    changed "a problem lacks its slug, window or example testcases (question.q.title_slug, question.winid, question.q.testcase_list)"
  end
  local problem = { slug = fetched.title_slug, winid = q.winid, examples = examples, meta = fetched.meta_data }
  questions[problem] = q
  return problem
end

--- The description of `problem` as LeetCode sent it, untrusted HTML; nil when LeetCode sent none.
---@param problem user.leetcode.Problem
---@return string?
function M.description_html(problem)
  local fetched = assert(questions[problem], "description_html takes a problem of problem_of").q
  if type(fetched) ~= "table" or fetched.content == nil then
    changed "a problem no longer keeps its description (question.q.content)"
  end
  return type(fetched.content) == "string" and fetched.content or nil
end

--- Puts a console of ours in place of leetcode.nvim's for the problem `q` (leetcode.nvim's object, as its
--- `question_enter` hook gets it), and returns true: `make` is called once with the problem and gives what the
--- console does. Returns false, without calling `make`, when the problem has such a console already (a language
--- of it opened: the plugin runs the hook again). Raises, with the problem's console untouched and `make` not
--- called, when the plugin's console is not what this file knows.
---@param q table
---@param make fun(problem: user.leetcode.Problem): user.leetcode.ConsoleHandlers
---@return boolean installed
function M.install_console(q, make)
  local old = type(q) == "table" and q.console
  if consoles[old] ~= nil then return false end
  local known = type(old) == "table" and type(old.testcase) == "table" and type(old.result) == "table"
  local methods = known
      and {
        old.run,
        old.toggle,
        old.unmount,
        old.testcase.content,
        old.testcase.snapshot,
        old.result.handle,
        old.result.clear,
      }
    or {}
  if not known or #vim.tbl_filter(function(method) return type(method) == "function" end, methods) ~= 7 then
    changed "a problem's console is not what the testcase panel replaces (question.console: run, toggle, unmount, testcase.content, testcase.snapshot, result.handle, result.clear)"
  end
  local problem = M.problem_of(q)
  wrap_interpreter()
  -- The plugin's console made two buffers for each of its two popups as the problem opened, one for the text and
  -- one for the border. Without autocommands: nui has one on each popup that unmounts the console's layout, which
  -- makes two more popups and their buffers (nui.layout; lua/leetcode-ui/layout/console.lua, unmount).
  for _, popup in ipairs { old.testcase, old.result } do
    for _, part in ipairs { popup, type(popup.border) == "table" and popup.border or {} } do
      local buf = part.bufnr
      if type(buf) == "number" and vim.api.nvim_buf_is_valid(buf) and #vim.fn.win_findbuf(buf) == 0 then
        vim.cmd.bwipeout { args = { buf }, bang = true, mods = { noautocmd = true } }
      end
    end
  end

  local handlers = make(problem)
  local console
  local function open() return consoles[console] end
  console = strict("question.console", {
    run = function(_, submit) handlers.run(submit == true) end,
    toggle = function() handlers.toggle() end,
    -- (never raises: leetcode.nvim would stop closing the problem there, before its description and its own
    -- record of the problem: lua/leetcode-ui/question.lua, _unmount)
    unmount = function()
      if not open() then return end
      consoles[console] = false
      call_panel(handlers.close)
    end,
    testcase = strict("question.console.testcase", {
      content = function() return handlers.sent_text() end,
      snapshot = function()
        if open() then call_panel(handlers.accepted) end
      end,
    }),
    result = strict("question.console.result", {
      clear = function() end,
      handle = function(_, item)
        if open() then call_panel(handlers.result, item) end
        record_submission(problem.slug, item)
      end,
    }),
  })
  consoles[console] = handlers
  q.console = console
  return true
end

-- leetcode.nvim's runner (lua/leetcode/runner/init.lua).
local function runner()
  local Runner = require "leetcode.runner"
  if type(Runner.running) ~= "boolean" or type(Runner.init) ~= "function" or type(Runner.run) ~= "function" then
    changed "its runner is not what the testcase panel starts (leetcode.runner: running, init, run)"
  end
  return Runner
end

--- Whether a run or submission, of any problem, is still waiting for its verdict: leetcode.nvim sends no other
--- until then.
---@return boolean
function M.runner_busy() return runner().running end

--- Has leetcode.nvim run (`submit` false) or submit the code of `problem`, as its own console does
--- (lua/leetcode-ui/layout/console.lua, run): through its runner, which builds the request, shows the spinner and
--- refuses a second run. Returns false, the plugin having said why, when the solution lacks its code markers.
--- Otherwise true, and should the plugin then send nothing (it logs why), `on_not_sent` is called, on a later
--- turn of the loop.
---@param problem user.leetcode.Problem
---@param submit boolean
---@param on_not_sent fun()
---@return boolean started
function M.run(problem, submit, on_not_sent)
  local q = assert(questions[problem], "run takes a problem of problem_of")
  local Runner = runner()
  if type(q.editor_section_range) ~= "function" then
    changed "a problem no longer finds its code section (question:editor_section_range)"
  end
  local range = q:editor_section_range "code"
  if type(range) ~= "table" or type(range.is_valid_or_log) ~= "function" then
    changed "a code section no longer says whether it is whole (is_valid_or_log)"
  end
  if not range.is_valid_or_log() then return false end
  local sent = false
  on_sent[q] = function() sent = true end
  -- (scheduled by the plugin: the function below is scheduled after it, and so runs after it)
  Runner:init(q):run(submit)
  vim.schedule(function()
    on_sent[q] = nil
    if not sent then on_not_sent() end
  end)
  return true
end

---------------------------------------------------------------------------------- the description's window
-- A problem's description is a split at the left of its tab (lua/leetcode-ui/split/description.lua). The views
-- of lua/user/leetcode/pane/ are shown in its window, as the website shows Description, Editorial, Solutions
-- and Submissions in one pane: the plugin closes that window with the problem, whatever buffer it shows.

-- How the plugin sets the description's window up (Description:mount), for a view to look alike. Window options
-- set for one buffer do not carry over to the next buffer shown in the window.
M.DESCRIPTION_LOOK = {
  winhighlight = "Normal:NormalFloat,FloatBorder:FloatBorder",
  wrap = true,
  colorcolumn = "",
  foldlevel = 999,
  foldcolumn = "1",
  cursorcolumn = false,
  cursorline = false,
  number = false,
  relativenumber = false,
  list = false,
  spell = false,
  signcolumn = "no",
  linebreak = true,
}

-- leetcode.nvim's object of the problem in `tabpage`.
local function question_in(tabpage)
  if not M.loaded() then return nil end
  for _, tab in ipairs(question_tabs()) do
    if tab.tabpage == tabpage then return tab.question end
  end
end

-- The description of the problem in `tabpage`.
local function description_of(tabpage)
  local q = question_in(tabpage)
  if not q then return nil end
  local description = q.description
  if
    type(description) ~= "table"
    or type(description.show) ~= "function"
    or type(description.hide) ~= "function"
    or type(description.visible) ~= "boolean"
  then
    changed "a problem's description is not the split the views are shown in (question.description: show, hide, visible)"
  end
  return description
end

--- The window of the description of the problem in `tabpage`, while it is shown, whatever buffer it shows.
---@param tabpage integer
---@return integer?
function M.description_window(tabpage)
  local description = description_of(tabpage)
  local win = description and description.visible and description.winid
  return type(win) == "number" and vim.api.nvim_win_is_valid(win) and win or nil
end

--- Whether that window shows the description itself.
---@param tabpage integer
---@return boolean
function M.description_shown(tabpage)
  local win = M.description_window(tabpage)
  return win ~= nil and vim.api.nvim_win_get_buf(win) == description_of(tabpage).bufnr
end

-- Puts `buf` into the description's window `win`, which keeps its buffer otherwise (winfixbuf), as the plugin's
-- own helper does (lua/leetcode-ui/utils.lua, win_set_buf). With the window current: heirline's handlers act on
-- the current window, taking it for the buffer's.
local function swap_into(win, buf)
  vim.api.nvim_set_option_value("winfixbuf", false, { win = win })
  vim.api.nvim_win_call(win, function() vim.api.nvim_win_set_buf(win, buf) end)
  vim.api.nvim_set_option_value("winfixbuf", true, { win = win })
end

-- The description's window of the problem in `tabpage`, the current tab, shown first when it is hidden; nil in a
-- tab without a problem.
local function opened_description(tabpage)
  local description = description_of(tabpage)
  if not description then return nil end
  if not M.description_window(tabpage) then
    -- (the plugin opens the split in the current tab)
    assert(tabpage == vim.api.nvim_get_current_tabpage(), "the description is opened in the current tab only")
    description:show()
  end
  local win = M.description_window(tabpage)
  if not win or type(description.bufnr) ~= "number" then
    changed "a shown description has no window or buffer (question.description: winid, bufnr)"
  end
  return win
end

--- Shows `buf` in the description's window of the problem in `tabpage`, opening that window when the
--- description is hidden (then `tabpage` must be the current tab), with the description's look. Returns the
--- window, or nil in a tab without a problem.
---@param tabpage integer
---@param buf integer
---@return integer?
function M.show_in_description(tabpage, buf)
  local win = opened_description(tabpage)
  if not win then return nil end
  swap_into(win, buf)
  for name, value in pairs(M.DESCRIPTION_LOOK) do
    vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
  end
  return win
end

--- Puts the description itself back into its window in `tabpage`, opening the window when it is hidden. Returns
--- the window, or nil in a tab without a problem.
---@param tabpage integer
---@return integer?
function M.show_description(tabpage)
  local win = opened_description(tabpage)
  if not win then return nil end
  local buf = description_of(tabpage).bufnr
  if vim.api.nvim_win_get_buf(win) ~= buf then swap_into(win, buf) end
  return win
end

------------------------------------------------------------------------------------------ the code section

--- Why a solution's code is not read or replaced.
M.NO_CODE_SECTION = "The solution lacks its `@leet start` and `@leet end` lines, in that order."
M.CODE_HAS_MARKER =
  "The code holds a line with `@leet start` or `@leet end`, which would cut the solution's code short."

-- The solution's code section of the problem in `tabpage`, as leetcode.nvim finds it
-- (lua/leetcode-ui/question.lua, editor_section_range): the lines between its markers.
local function code_range(tabpage)
  local q = question_in(tabpage)
  if not q then return nil end
  if type(q.editor_section_range) ~= "function" or type(q.editor_section_replace) ~= "function" then
    changed "a problem no longer finds and replaces its code section (question: editor_section_range, editor_section_replace)"
  end
  local range = q:editor_section_range "code"
  if type(range) ~= "table" or type(range.lines) ~= "table" then
    changed "a code section no longer has the solution's lines (editor_section_range: lines)"
  end
  local first, last = range.start_i, range.end_i
  -- (an empty section ends on the line before its first)
  if type(first) ~= "number" or type(last) ~= "number" or first > last + 1 then return nil end
  return q, range.lines, first, last
end

---@class user.leetcode.CodeSection the solution's lines
---@field before string[] up to and with the start marker
---@field code string[]
---@field after string[] from the end marker on

--- The solution of the problem in `tabpage`, cut at its code section; nil, and why, without a whole section.
---@param tabpage integer
---@return user.leetcode.CodeSection?
---@return string? reason
function M.code_section(tabpage)
  local q, lines, first, last = code_range(tabpage)
  if not q then return nil, M.NO_CODE_SECTION end
  return {
    before = vim.list_slice(lines, 1, first - 1),
    code = vim.list_slice(lines, first, last),
    after = vim.list_slice(lines, last + 1),
  }
end

-- Whether a line of `code` holds a marker of the code section: leetcode.nvim takes the last line with one for
-- the section's end, so such code would be cut short the next time the section is read.
local function has_marker(code)
  local utils = require "leetcode.utils"
  if type(utils.section_tag) ~= "function" then changed "it no longer names its code markers (utils.section_tag)" end
  local first, last = utils.section_tag("code", true), utils.section_tag("code", false)
  return vim.iter(code):any(function(line) return line:find(first, 1, true) or line:find(last, 1, true) end)
end

--- The lines of the solution of the problem in `tabpage` with `code` in place of its code, the solution itself
--- untouched; nil, and why, when it has no whole code section or `code` holds a marker.
---@param tabpage integer
---@param code string[]
---@return string[]?
---@return string? reason
function M.solution_with(tabpage, code)
  local section, reason = M.code_section(tabpage)
  if not section then return nil, reason end
  if has_marker(code) then return nil, M.CODE_HAS_MARKER end
  return vim.list_extend(vim.list_extend(section.before, code), section.after)
end

--- Makes `code` the solution's code of the problem in `tabpage`, as one change that `u` takes back, and returns
--- true; nil, and why, with the solution untouched, when it has no whole code section or `code` holds a marker.
---@param tabpage integer
---@param code string[]
---@return true?
---@return string? reason
function M.replace_code(tabpage, code)
  local q = code_range(tabpage)
  if not q then return nil, M.NO_CODE_SECTION end
  if has_marker(code) then return nil, M.CODE_HAS_MARKER end
  q:editor_section_replace(code, "code")
  return true
end

local start_tab -- the tab page the last :Leet was run from
local start_directory -- Neovim's global directory then
local standalone_off = false

--- Makes every :Leet start leetcode.nvim in a tab of its own, whatever else is open. Without this the plugin
--- replaces the window's buffer when no other buffer is listed (the dashboard, an empty Neovim), `:Leet exit` then
--- runs `qa!`, and a single modified buffer is deleted with its edits (lua/leetcode.lua, should_skip). Notes the
--- tab :Leet was run from (`start_tab`) and the global directory. Once per Neovim, from lua/plugins/leetcode.lua:
--- later calls do nothing.
function M.never_standalone()
  if standalone_off then return end
  local leetcode = require "leetcode"
  if type(leetcode.should_skip) ~= "function" then
    changed "it no longer decides how to start in leetcode.should_skip"
  end
  -- (the plugin calls it through its module table: lua/leetcode-plugins/non_standalone/leetcode.lua, start)
  leetcode.should_skip = function(on_vimenter)
    -- A start on VimEnter is the plugin's `nvim leetcode.nvim`, which this config does not use. It comes only when
    -- the plugin was loaded before VimEnter, as by `nvim +Leet` (or -c Leet): the plugin's setup adds its VimEnter
    -- start, and that :Leet has started it already. A second start would mount a second menu.
    if on_vimenter then return true end
    -- (before the plugin's `tabe`: this is still the tab :Leet was run from)
    start_tab = vim.api.nvim_get_current_tabpage()
    start_directory = vim.fn.getcwd(-1, -1)
    return false, false
  end
  standalone_off = true
end

--- The tab page the last :Leet was run from, which may have been closed since; nil before the first :Leet.
---@return integer?
function M.start_tab() return start_tab end

-- leetcode.nvim makes its storage directory the global one before its `enter` hooks, and after its `leave` hooks the
-- directory of the window :Leet was run from (lua/leetcode-plugins/non_standalone/leetcode.lua, start and stop).

--- For the `enter` hook: makes the global directory what it was before :Leet. As :cd does, it drops the current
--- tab's and window's own.
function M.restore_global_directory() vim.api.nvim_set_current_dir(start_directory) end

-- The directory that the window `win` of the current tab (0: the current one), or the tab itself (-1), has of its own.
local function own_directory(win) return vim.fn.haslocaldir(win, 0) == 1 and vim.fn.getcwd(win, 0) or nil end

--- For the `leave` hook, with the tab current that LeetCode leaves you in: keeps the global directory, and that
--- tab's and window's own, through the end of leetcode.nvim's exit.
function M.keep_directories()
  local tab, win = vim.api.nvim_get_current_tabpage(), vim.api.nvim_get_current_win()
  local global, tab_own, win_own = vim.fn.getcwd(-1, -1), own_directory(-1), own_directory(0)
  vim.schedule(function()
    -- (`win` may have closed since, as the menu's does; :cd and :tcd drop the own directory of the one now current)
    if vim.api.nvim_get_current_win() ~= win then win_own = own_directory(0) end
    if vim.fn.getcwd(-1, -1) ~= global then vim.api.nvim_set_current_dir(global) end
    if tab_own and vim.api.nvim_get_current_tabpage() == tab then vim.cmd.tcd(vim.fn.fnameescape(tab_own)) end
    if win_own then vim.cmd.lcd(vim.fn.fnameescape(win_own)) end
  end)
end

------------------------------------------------------------------------------------------------ request guards
-- leetcode.nvim's requests go through leetcode.api.utils: curl(method, params) and handle_res(out), both called
-- through the module's table (also for its retries). plenary.curl calls back from a libuv callback, so the
-- guards are pure Lua there (errors.lua says why).

local guards_installed = false
local setup_wrapped = false

-- A pattern that matches the endpoints made from leetcode.nvim's URL template `template` ("/problems/%s/submit/"),
-- by its fixed parts only: whatever a slug or id holds, a "/" too, its request keeps its guards.
local function endpoint_pattern(template) return "^" .. vim.pesc(template):gsub("%%%%s", ".+") .. "$" end

local function matches_any(text, patterns)
  return vim.iter(patterns):any(function(pattern) return text:match(pattern) ~= nil end)
end

-- curl's extra arguments `raw` with a time limit. (A retry brings the arguments it was given back through the
-- guard, which keeps the one limit.)
local function with_max_time(raw)
  raw = vim.list_extend({}, raw or {})
  if not vim.tbl_contains(raw, "--max-time") then vim.list_extend(raw, { "--max-time", tostring(M.REQUEST_MAX_S) }) end
  return raw
end

-- `callback` of a submission, telling of an error after which it may still have been recorded.
local function noting_maybe_recorded(callback)
  return function(res, err, ...)
    if err and errors.may_have_arrived(err.status, err.code) then err.msg = err.msg .. errors.MAYBE_RECORDED end
    return callback(res, err, ...)
  end
end

-- utils.curl with the guards. A request that fails before LeetCode answers reaches its caller as an error with
-- one of errors.lua's texts (without them plenary raises inside its libuv callback, the caller never hears, and
-- the runner stays busy until Neovim restarts); a raise as the request starts does too, without its message,
-- which quotes curl's arguments, the Cookie header among them. Runs, submissions and checks of their verdict get
-- a time limit. A submission is not retried, as a submission sent twice counts twice; nor is a request without a
-- callback (opening a problem): the plugin retries a server error five times while Neovim waits, up to a minute
-- frozen, where pressing again is cheaper.
local function guarded_curl(curl, judged, submit)
  return function(method, params)
    params = vim.tbl_extend("force", {}, params or {})
    local endpoint = params.endpoint or ""
    if matches_any(endpoint, judged) then params.raw = with_max_time(params.raw) end
    if endpoint:match(submit) then
      params.retry = 0
      if params.callback then params.callback = noting_maybe_recorded(params.callback) end
    end
    local callback = params.callback
    if callback then
      -- (the callback utils.curl was given expects the main loop: it wraps it itself for its own path)
      local function fail(err)
        vim.schedule(function() callback(nil, err) end)
      end
      params.on_error = function(failure) fail { code = failure.exit, msg = errors.curl_failure(failure.exit) } end
      if not pcall(curl, method, params) then fail { code = errors.START_FAILED_CODE, msg = errors.START_FAILED } end
      return
    end
    -- Without a retry, utils.curl returns what handle_res gave: an error, or the decoded answer (vim.NIL for a
    -- JSON null), never nothing. (Its retry without a callback drops what the retry returned:
    -- lua/leetcode/api/utils.lua, utils.curl.)
    params.retry = 0
    local failure
    params.on_error = function(err) failure = err.exit end
    local ran, res, err = pcall(curl, method, params)
    if failure then return nil, { code = failure, msg = errors.curl_failure(failure) } end
    -- (a failed start, or plenary's time limit for a request without a callback)
    if not ran then return nil, { code = errors.START_FAILED_CODE, msg = errors.REQUEST_FAILED } end
    return res, err
  end
end

-- utils.handle_res with the guards: an error's text is one of errors.lua's, and a success whose body is no JSON
-- (a Cloudflare page with 200) is an error instead of a raise, which would leave the runner busy. The plugin's own
-- fields of an error (`response`, `out`) stay; nothing of ours shows them.
local function guarded_handle_res(handle_res, website)
  return function(out)
    -- Only a request without a callback gets here with a failure, as plenary's empty answer: the curl guard has
    -- its exit code. Status 0 (plenary's "no status") keeps utils.curl's retry check, which compares it, working.
    if out.exit ~= 0 then return nil, { code = errors.START_FAILED_CODE, status = 0, msg = errors.REQUEST_FAILED } end
    local handled, res, err = pcall(handle_res, out)
    if not handled then return nil, { code = 0, status = out.status, msg = errors.unreadable(out.status, website) } end
    if err and err.status then err.msg = errors.classify(err.status, out.headers, out.body, website) end
    return res, err
  end
end

--- What the user is told when LeetCode's answer for a problem names it in a form that is not opened.
M.UNSAFE_PROBLEM = "LeetCode's answer names the problem in a form that is not opened"

-- Whether `text` has the form of a problem's number on the website ("1"): letters, digits, "-" and ".", but no
-- "..". leetcode.cn has numbers with other characters (spaces, Chinese), which this refuses: this config is used
-- with leetcode.com.
local function is_frontend_id(text)
  return type(text) == "string" and text:match "^[0-9A-Za-z%-%.]+$" ~= nil and not text:find("..", 1, true)
end

-- question.by_title_slug with the guard. leetcode.nvim builds a solution's file name from the answer's frontend_id
-- and title_slug, writes the template there and runs `$tabe <path>` unescaped (lua/leetcode-ui/question.lua,
-- Question:path and create_buffer): a slug holding "|" would run an Ex command, an id holding "../" write outside
-- the solutions directory. Every way of opening a problem (its pickers, random, the daily problem, open_problem)
-- fetches it here first, in Question:mount, which gives up on no answer as after a failed request (and then warns
-- "Question is for premium users only", as it does after one). So such an answer is told and dropped before
-- anything is written or opened.
local function guarded_question(by_title_slug)
  return function(...)
    local q = by_title_slug(...)
    if type(q) ~= "table" or (M.is_slug(q.title_slug) and is_frontend_id(q.frontend_id)) then return q end
    vim.notify(M.UNSAFE_PROBLEM, vim.log.levels.ERROR, { title = "LeetCode" })
    return nil
  end
end

-- How long LeetCode is left alone between two checks of a verdict, in milliseconds: until it has started to
-- judge, and while it judges. (leetcode.nvim's own numbers for an account without Premium:
-- lua/leetcode/api/interpreter.lua, listener. Its spelling of `state` there gives every account the first.)
local CHECK_MS = { waiting = 450, judging = 900 }

-- interpreter.listener with an end. It asks LeetCode for the verdict of the run or submission `id` until there
-- is one, and tells `callback` as the plugin's does: a verdict; or nil and LeetCode's state; or nil, nil and an
-- error. The plugin's own asks without end while LeetCode names no verdict, and raises on a verdict it cannot
-- read (an accepted run without `compare_result`): both leave the runner busy, for every problem, until Neovim
-- restarts. Here both end as an error, which frees the runner (lua/leetcode/runner/init.lua, callback), and
-- nothing is asked after it.
local function listener_with_end(interpreter, website)
  return function(id, callback)
    local give_up_at = vim.uv.hrtime() + M.VERDICT_MAX_S * 1e9
    local function ask()
      if vim.uv.hrtime() >= give_up_at then
        return callback(nil, nil, { msg = errors.no_verdict(M.VERDICT_MAX_S, website) })
      end
      interpreter.check(id, function(item, err)
        if err then return callback(nil, nil, err) end
        if type(item) ~= "table" then return callback(nil, nil, { msg = errors.verdict_unreadable(website) }) end
        if type(item.status_code) == "number" then
          local read, verdict = pcall(interpreter.handle_item, interpreter, item)
          if not read or type(verdict) ~= "table" then
            return callback(nil, nil, { msg = errors.verdict_unreadable(website) })
          end
          return callback(verdict)
        end
        callback(nil, item.state)
        vim.defer_fn(ask, item.state == "STARTED" and CHECK_MS.judging or CHECK_MS.waiting)
      end)
    end
    ask()
  end
end

local function install_guards(website)
  if guards_installed then return end
  local utils = require "leetcode.api.utils"
  local urls = require "leetcode.api.urls"
  local question = require "leetcode.api.question"
  local interpreter = require "leetcode.api.interpreter"
  if type(utils.curl) ~= "function" or type(utils.handle_res) ~= "function" then
    changed "its requests no longer go through leetcode.api.utils (curl, handle_res)"
  end
  for _, name in ipairs { "interpret", "submit", "check" } do
    if type(urls[name]) ~= "string" then changed "it has no URLs to run, submit and check code (leetcode.api.urls)" end
  end
  if type(question.by_title_slug) ~= "function" then
    changed "it no longer fetches a problem with leetcode.api.question.by_title_slug"
  end
  for _, name in ipairs { "listener", "check", "handle_item" } do
    if type(interpreter[name]) ~= "function" then
      changed "it no longer waits for a verdict with leetcode.api.interpreter (listener, check, handle_item)"
    end
  end
  local judged = vim.tbl_map(endpoint_pattern, { urls.interpret, urls.submit, urls.check })
  utils.curl = guarded_curl(utils.curl, judged, endpoint_pattern(urls.submit))
  utils.handle_res = guarded_handle_res(utils.handle_res, website)
  -- (Question:mount calls it through the module's table: lua/leetcode-ui/question.lua)
  question.by_title_slug = guarded_question(question.by_title_slug)
  -- (interpreter.run calls it through the module's table: lua/leetcode/api/interpreter.lua)
  interpreter.listener = listener_with_end(interpreter, website)
  guards_installed = true
end

--- Guards leetcode.nvim's requests from its next start on: honest fixed texts for failed requests (errors.lua),
--- no runner left busy by a request that failed before LeetCode answered, a time limit on runs, submissions and
--- their checks, an end to the wait for a verdict, no retried submission and no request retried while Neovim
--- waits, and no problem opened whose answer names it in a form that could run a command or write elsewhere. Once per Neovim, from
--- lua/plugins/leetcode.lua: later calls do nothing.
---@param website user.leetcode.Website what the texts name for finishing on the website
function M.guard_requests(website)
  vim.validate("website.copy", website.copy, "string")
  vim.validate("website.open", website.open, "string")
  if setup_wrapped then return end
  local config = require "leetcode.config"
  if type(config.setup) ~= "function" then changed "it no longer starts with leetcode.config.setup" end
  local setup = config.setup
  -- Every start calls it through the module's table (lua/leetcode-plugins/non_standalone/leetcode.lua, start)
  -- before the menu's first request; and the request modules cannot be required before it has run once
  -- (lua/leetcode/cache/cookie.lua reads the cache directory as it is first required).
  config.setup = function(...)
    setup(...)
    install_guards(website)
  end
  setup_wrapped = true
end

---------------------------------------------------------------------------------------- queries of our own

--- How long, in seconds, curl may take over a query of lua/user/leetcode/queries.lua.
M.QUERY_MAX_S = 20

--- Why a query has no answer, besides the texts of a failed request (errors.lua).
M.ONLY_COM = "These views work with leetcode.com only."
M.GRAPHQL_ERROR = "LeetCode answered with an error."
M.UNEXPECTED_ANSWER = "LeetCode sent an answer of an unexpected shape."

--- Sends the GraphQL `query` with `variables` to LeetCode, as leetcode.nvim sends its own (its headers, the
--- session's cookie when there is one, the request guards), once: a server error is not asked again, where the
--- plugin would repeat the request five times at once. `on_done` is called once, on the main loop, with the
--- answer's `data`, or with nil and a fixed text that says why there is none. GraphQL reports an error with
--- status 200, in a list `errors` whose messages can quote the request: they are never shown. With `partial`
--- the data is given although the answer has errors too (LeetCode sends what it could resolve). Sends nothing
--- for another site than leetcode.com, whose schema alone the queries were checked against.
---@param query string
---@param variables table
---@param on_done fun(data: table?, reason: string?)
---@param partial boolean?
function M.graphql(query, variables, on_done, partial)
  if not guards_installed then
    error("plugin.graphql before leetcode.nvim has started: the request would go unguarded", 2)
  end
  if M.domain() ~= "com" then
    vim.schedule(function() on_done(nil, M.ONLY_COM) end)
    return
  end
  local utils = require "leetcode.api.utils"
  if type(utils.query) ~= "function" then changed "it no longer sends GraphQL with leetcode.api.utils.query" end
  utils.query(query, variables, {
    retry = 0,
    raw = { "--max-time", tostring(M.QUERY_MAX_S) },
    callback = function(res, err)
      if err then return on_done(nil, type(err.msg) == "string" and err.msg or errors.REQUEST_FAILED) end
      if type(res) ~= "table" then return on_done(nil, M.UNEXPECTED_ANSWER) end
      local has_data = type(res.data) == "table"
      local has_errors = type(res.errors) == "table" and next(res.errors) ~= nil
      if has_errors and not (partial and has_data) then return on_done(nil, M.GRAPHQL_ERROR) end
      if not has_data then return on_done(nil, M.UNEXPECTED_ANSWER) end
      on_done(res.data)
    end,
  })
end

-- The list of buttons on the menu's page `page` (a module leetcode-ui.group.page.<page>).
local function page_buttons(page)
  local module = require("leetcode-ui.group.page." .. page)
  local Object = require "nui.object"
  local Buttons = require "leetcode-ui.group.buttons.menu"
  for _, item in ipairs(type(module._) == "table" and module._.items or {}) do
    -- (is_instance raises on a table that is no object)
    if type(item) == "table" and item.class and Object.is_instance(item, Buttons) then return item end
  end
  changed(("its %s page has no button list"):format(page))
end

--- Puts a button at `index` among the buttons of the menu's page `page` ("signin", "menu", ...: the name of its
--- module in lua/leetcode-ui/group/page/) and redraws the menu. The first button is the cursor's first stop, and
--- what <CR> presses there. Once per Neovim for a page and key: later calls do nothing. Raises when another
--- button there has `spec.key`, or `index` is outside the list.
---@param page string
---@param index integer
---@param spec { text: string, icon: string, key: string, on_press: fun() }
function M.add_button(page, index, spec)
  local list = page_buttons(page)
  local mine = added_buttons[page] and added_buttons[page][spec.key]
  if mine and vim.tbl_contains(list._.items, mine) then return end
  for _, item in ipairs(list._.items) do
    if type(item._) == "table" and item._.opts and item._.opts.sc == spec.key then
      error(("leetcode.nvim's %s page has a button on %s already"):format(page, spec.key), 0)
    end
  end
  if index < 1 or index > #list._.items + 1 then
    error(("leetcode.nvim's %s page has %d buttons: none can be put at %d"):format(page, #list._.items, index), 0)
  end
  local Button = require "leetcode-ui.lines.button.menu"
  local button = Button(spec.text, { icon = spec.icon, sc = spec.key, on_press = spec.on_press })
  added_buttons[page] = added_buttons[page] or {}
  added_buttons[page][spec.key] = button
  table.insert(list._.items, index, button)
  _G._Lc_state.menu:draw()
end

local close_all_hooks = {} ---@type fun()[]
local close_all_wrapped = false

--- Has `fn` run just before leetcode.nvim closes its problems as it is left (:Leet exit, the menu's Exit), while
--- they are all still open, before any of its windows closes and before its leave hooks. Hooks run in the order
--- they were added; one that raises is reported and stops neither the others nor the exit. Adding a hook that is
--- there already does nothing.
---@param fn fun()
function M.add_close_all_hook(fn)
  vim.validate("fn", fn, "function")
  if not close_all_wrapped then
    local command = require "leetcode.command"
    if type(command.q_close_all) ~= "function" then
      changed "it no longer closes its problems with leetcode.command.q_close_all"
    end
    local close_all = command.q_close_all
    -- (its menu calls it through the module's table as it unmounts, first thing:
    -- lua/leetcode-ui/renderer/menu.lua, Menu:unmount)
    command.q_close_all = function(...)
      for _, hook in ipairs(close_all_hooks) do
        local ran, err = xpcall(hook, debug.traceback)
        if not ran then
          vim.notify(("LeetCode: a step before closing the problems failed: %s"):format(err), vim.log.levels.ERROR)
        end
      end
      return close_all(...)
    end
    close_all_wrapped = true
  end
  if not vim.tbl_contains(close_all_hooks, fn) then table.insert(close_all_hooks, fn) end
end

--- Takes `fn` out of the hooks add_close_all_hook added.
---@param fn fun()
function M.remove_close_all_hook(fn)
  -- (a new list: the wrapper may be going through the old one)
  close_all_hooks = vim.tbl_filter(function(hook) return hook ~= fn end, close_all_hooks)
end

--- Adds `:Leet cookie <name>`, which calls `fn` (with the plugin's table of options, which it may ignore).
---@param name string
---@param fn fun()
function M.add_cookie_command(name, fn)
  local commands = require("leetcode.command").commands
  if type(commands) ~= "table" or type(commands.cookie) ~= "table" then changed "it has no :Leet cookie commands" end
  local taken = commands.cookie[name]
  if taken and taken[1] ~= fn then error((":Leet cookie %s is leetcode.nvim's own now"):format(name), 0) end
  commands.cookie[name] = { fn }
end

--- "com" or "cn", as leetcode.nvim is set up.
---@return string
function M.domain() return require("leetcode.config").domain end

--- Whether leetcode.nvim holds a session LeetCode accepted.
---@return boolean
function M.signed_in() return require("leetcode.config").auth.is_signed_in == true end

--- The name of the LeetCode account leetcode.nvim is signed in to.
---@return string
function M.user_name()
  local name = require("leetcode.config").auth.name
  if type(name) ~= "string" or name == "" then changed "it keeps no account name after a sign-in (config.auth.name)" end
  return name
end

--- The file leetcode.nvim keeps its cookie in. The plugin computes it in lua/leetcode/cache/cookie.lua when that
--- module is first required; `store` checks at every sign-in that both agree.
---@return string
function M.cookie_path()
  local config = require "leetcode.config"
  if not config.storage.cache then error("leetcode.nvim has not started: its cache directory is not set", 0) end
  return config.storage.cache:joinpath(("cookie%s"):format(config.is_cn and "_cn" or "")).filename
end

-- What leetcode.nvim reads from its cookie file, or nil when it reads nothing there.
local function stored()
  local read, text = pcall(require("leetcode.cache.cookie").read)
  return read and text or nil
end

--- Stores the Cookie string `cookie` where leetcode.nvim reads it, in a file only the user can read, without
--- checking it with LeetCode. Returns why it could not (a text that never holds the cookie).
---@param cookie string
---@return string? problem
function M.store(cookie)
  local _, bad = require("leetcode.cache.cookie").parse(cookie)
  if bad then return "the session is not in the form leetcode.nvim takes" end
  local path = M.cookie_path()
  local fd, open_err = vim.uv.fs_open(path, "w", PRIVATE)
  if not fd then return open_err end
  -- (before the write: a file the paste prompt made is 0644, and its mode stays as it was)
  local chmoded, chmod_err = vim.uv.fs_fchmod(fd, PRIVATE)
  local written, write_err
  if chmoded then
    written, write_err = vim.uv.fs_write(fd, cookie)
  end
  vim.uv.fs_close(fd)
  if not chmoded then return ("%s: %s"):format(path, chmod_err) end
  if not written then return ("%s: %s"):format(path, write_err) end
  if stored() ~= cookie then return changed_text(("it does not read its cookie from %s"):format(path)) end
end

--- Whether leetcode.nvim's cookie file still holds `cookie`.
---@param cookie string
---@return boolean
function M.holds(cookie) return stored() == cookie end

--- Narrows the cookie file a paste may have made (0644) to the user.
function M.protect_cookie_file()
  local path = M.cookie_path()
  if vim.uv.fs_stat(path) then assert(vim.uv.fs_chmod(path, PRIVATE)) end
end

--- Checks the stored cookie with LeetCode without blocking Neovim. `on_done` is called once, on the main loop:
--- "ok"; "refused" and the plugin's reason (the plugin has then deleted the cookie file and forgotten the
--- session); "failed", a reason and maybe the HTTP status (the file is kept); or "timeout" when no answer came
--- within `timeout_ms`. A reason is a fixed text: never LeetCode's words, nor an error raised while the cookie was
--- in play. Only once the request guards are in place (guard_requests; they come with :Leet's start).
---@param timeout_ms integer
---@param on_done fun(answer: "ok"|"refused"|"failed"|"timeout", reason: string?, status: integer?)
function M.verify(timeout_ms, on_done)
  -- (without the guards a failure's text is the plugin's, built from LeetCode's answer)
  if not guards_installed then error("plugin.verify needs the request guards, which :Leet installs", 0) end
  local answered = false
  local timer = assert(vim.uv.new_timer())
  local function answer(...)
    if answered then return end
    answered = true
    if not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    on_done(...)
  end
  -- (a backstop: curl has no time limit for this request, and leetcode.nvim retries a server error five times)
  timer:start(timeout_ms, 0, vim.schedule_wrap(function() answer "timeout" end))
  local started = pcall(require("leetcode.api.auth").user, function(_, err)
    if not err then
      answer "ok"
    elseif err.code == nil then
      -- Only Auth.handle (lua/leetcode/api/auth.lua) makes an error without a code, and its messages are
      -- string literals there ("Cookie expired?", ...): they hold nothing LeetCode sent.
      answer("refused", tostring(err.msg))
    else
      -- (one of errors.lua's texts: the guards have replaced the plugin's, which quotes LeetCode's answer)
      answer("failed", err.msg, err.status)
    end
  end)
  -- (the error quotes what was in play, the Cookie header among it)
  if not started then answer("failed", errors.START_FAILED) end
end

--- Opens leetcode.nvim's signed-in menu.
function M.start_session() require("leetcode.command").start_user_session() end

--- Shows the sign-in page, unless the menu shows it already.
function M.show_signin()
  local menu = _G._Lc_state and _G._Lc_state.menu
  if menu and menu._.items[1] ~= require "leetcode-ui.group.page.signin" then
    require("leetcode.command").set_menu_page "signin"
  end
end

return M
