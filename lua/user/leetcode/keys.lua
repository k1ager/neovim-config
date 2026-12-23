-- The <Leader>L keys of LeetCode buffers ("LeetCode" in which-key), and the other <Leader> keys hidden there because
-- they have no use or harm the plugin's layout (lua/user/hidden_keys.lua). Each kind of LeetCode buffer
-- (buffers.kind) gets its own keys and hides its own list: a solution hides a few groups and keys, the plugin's
-- other buffers keep a few groups and hide the rest. Both are set again on every entry into such a buffer, which
-- picks up keys made since, and are undone when LeetCode is left, or when the buffer stops being a LeetCode buffer
-- (a solution shown in a tab of its own): nothing stays in other buffers. The keys run :Leet commands, the
-- plugin's documented interface, or this configuration's own parts.
local buffers = require "user.leetcode.buffers"
local hidden_keys = require "user.hidden_keys"

local M = {}

--- What every LeetCode key starts with.
M.GROUP = "<Leader>L"

-- Where a key exists: in a problem's solution only; in its solution and the other buffers of that problem
-- (description and the views in its place, testcase panel, info); or there and in the menu.
local SOLUTION = { solution = true }
local PROBLEM = { solution = true, pane = true }
local EVERYWHERE = { solution = true, pane = true, menu = true }

local function pages() return require "user.leetcode.pages" end
local function pane() return require "user.leetcode.pane" end
local function solutions() return require "user.leetcode.solutions" end

-- A key of the testcase panel: its `action` (lua/user/leetcode/panel/init.lua, act) in the panel of the tab's
-- problem, from any of the problem's windows.
local function panel_key(name, lhs, desc, action)
  local function run() require("user.leetcode.panel").act(action) end
  return { name = name, lhs = lhs, desc = desc, run = run, where = PROBLEM }
end

-- The keys, by the name messages use for them (M.lhs). `run` is a :Leet subcommand, or a function of the buffer.
local KEYS = {
  { name = "run", lhs = "<Leader>Lr", desc = "Run against the testcases", run = "run", where = PROBLEM },
  { name = "submit", lhs = "<Leader>Ls", desc = "Submit", run = "submit", where = PROBLEM },
  -- (:Leet console reaches the panel, which has taken the place of the plugin's console)
  { name = "console", lhs = "<Leader>Lc", desc = "Testcase panel", run = "console", where = PROBLEM },
  panel_key("local_run", "<Leader>Lx", "Run on this machine", "run_here"),
  panel_key("local_debug", "<Leader>LX", "Debug this case", "debug_case"),
  panel_key("error_line", "<Leader>Lj", "Go to the error's line", "go_to_error"),
  panel_key("panel_tab", "<Leader>Lt", "Testcase / Test Result", "switch_tab"),
  panel_key("next_case", "<Leader>Ln", "Next case", "next_case"),
  panel_key("prev_case", "<Leader>LN", "Previous case", "prev_case"),
  panel_key("add_case", "<Leader>La", "Add a case (a copy of this one)", "copy_case"),
  panel_key("remove_case", "<Leader>Lk", "Remove this case", "remove_case"),
  panel_key("source", "<Leader>Lg", "Cases as source / as tabs", "toggle_source"),
  panel_key("reset_cases", "<Leader>LT", "Reset the testcases to the examples", "reset"),
  {
    name = "use_input",
    lhs = "<Leader>Lu",
    desc = "Use the failing input as a testcase",
    -- (of the submission whose view the cursor is in, else of the last run)
    run = function()
      if not pane().use_failing_input() then require("user.leetcode.panel").act "use_failing_input" end
    end,
    where = PROBLEM,
  },
  {
    name = "description",
    lhs = "<Leader>Ld",
    desc = "Description",
    run = function() pane().description() end,
    where = PROBLEM,
  },
  {
    name = "stats",
    lhs = "<Leader>LD",
    desc = "Description stats",
    run = function() pane().description(true) end,
    where = PROBLEM,
  },
  {
    name = "editorial",
    lhs = "<Leader>Le",
    desc = "Editorial",
    run = function() pane().open "editorial" end,
    where = PROBLEM,
  },
  {
    name = "community",
    lhs = "<Leader>Lw",
    desc = "Solutions",
    run = function() pane().open "solutions" end,
    where = PROBLEM,
  },
  {
    name = "submissions",
    lhs = "<Leader>Lh",
    desc = "Submissions",
    run = function() pane().open "submissions" end,
    where = PROBLEM,
  },
  { name = "info", lhs = "<Leader>Li", desc = "Hints, topics, similar problems", run = "info", where = PROBLEM },
  { name = "language", lhs = "<Leader>Ll", desc = "Language", run = "lang", where = PROBLEM },
  { name = "list", lhs = "<Leader>Lp", desc = "Problem list", run = "list", where = EVERYWHERE },
  { name = "random", lhs = "<Leader>LP", desc = "Random problem", run = "random", where = EVERYWHERE },
  { name = "daily", lhs = "<Leader>Lq", desc = "Question of the day", run = "daily", where = EVERYWHERE },
  { name = "yank", lhs = "<Leader>Ly", desc = "Copy the code", run = "yank", where = PROBLEM },
  {
    name = "last_submission",
    lhs = "<Leader>LH",
    desc = "Code of the last submission",
    run = "last_submit",
    where = PROBLEM,
  },
  {
    name = "reset",
    lhs = "<Leader>LR",
    desc = "Reset the code to LeetCode's template",
    run = function() solutions().reset() end,
    where = PROBLEM,
  },
  {
    name = "open",
    lhs = "<Leader>Lo",
    desc = "Open in the browser",
    run = function() pages().open "problem" end,
    where = PROBLEM,
  },
  {
    name = "pages",
    lhs = "<Leader>LO",
    desc = "Open a page in the browser",
    run = function() pages().pick() end,
    where = PROBLEM,
  },
  { name = "menu", lhs = "<Leader>Lm", desc = "Menu", run = "menu", where = EVERYWHERE },
  -- (in place of the global <Leader>x, whose buffer switch fails in the solution's window, which is winfixbuf)
  {
    name = "close",
    lhs = "<Leader>x",
    desc = "Close problem",
    run = function(buf) solutions().close(buf) end,
    where = SOLUTION,
  },
}

-- What is hidden after <Leader>, by kind of buffer: in a solution, whole groups and single keys; in the plugin's
-- other buffers, everything but a few groups, of which some keys go too. <Leader>d and F5-F11 stay for the
-- debugger, and <Leader>L, with this module's keys, is never hidden.
local SOLUTION_HIDES = {
  groups = { g = true, p = true, T = true, W = true, S = true, b = true, j = true },
  keys = { X = true, q = true, fg = true, fp = true, rE = true, Ac = true, uA = true, tn = true },
}
local OTHERS_KEEP = {
  groups = { f = true, h = true, u = true, w = true, t = true, A = true, d = true, L = true },
  but = { fg = true, fp = true, uA = true, tn = true, Ai = true, AR = true, Ac = true },
}

-- The part of `lhs` after <Leader>, or nil for a key that is no <Leader> key. (Not the leader itself: which-key's
-- trigger is a mapping of it.)
local function after_leader(lhs)
  local leader = vim.g.mapleader
  local rest = vim.startswith(lhs, leader) and lhs:sub(#leader + 1) or ""
  return rest ~= "" and rest or nil
end

local HIDES = {
  solution = function(lhs)
    local rest = after_leader(lhs)
    return rest ~= nil and (SOLUTION_HIDES.keys[rest] or SOLUTION_HIDES.groups[rest:sub(1, 1)]) == true
  end,
  pane = function(lhs)
    local rest = after_leader(lhs)
    return rest ~= nil and not (OTHERS_KEEP.groups[rest:sub(1, 1)] and not OTHERS_KEEP.but[rest])
  end,
}
HIDES.menu = HIDES.pane

---@class user.leetcode.keys.Record
---@field kind "solution"|"pane"|"menu"
---@field keys string[] the left-hand sides of this module's keys there
---@field shadowed user.hidden_keys.Shadowed[]

---@type table<integer, user.leetcode.keys.Record>
local records = {} -- by buffer, from on_enter to on_leave, while the buffer is loaded
local augroup -- from on_enter to on_leave

-- This module's keys in `buf`, of `kind`.
local function set_keys(buf, kind)
  local maps, set = { [M.GROUP] = { desc = "LeetCode" } }, {}
  for _, key in ipairs(KEYS) do
    if key.where[kind] then
      local run = key.run
      maps[key.lhs] = {
        type(run) == "string" and function() vim.cmd("Leet " .. run) end or function() run(buf) end,
        desc = key.desc,
      }
      set[#set + 1] = key.lhs
    end
  end
  require("astrocore").set_mappings({ n = maps }, { buffer = buf })
  return set
end

-- Takes this module's keys and shadows out of `buf`. (which-key keeps the group's name, which it shows only while
-- the group has keys.)
local function undecorate(buf)
  local record = records[buf]
  records[buf] = nil
  hidden_keys.restore(buf, record.shadowed)
  for _, lhs in ipairs(record.keys) do
    vim.keymap.del("n", lhs, { buffer = buf })
  end
end

-- Gives `buf` the keys and hidden keys of the kind of LeetCode buffer it is now, or takes them away when it is none.
local function decorate(buf)
  local kind = buffers.kind(buf)
  local record = records[buf]
  if record and record.kind ~= kind then
    undecorate(buf)
    record = nil
  end
  if not kind then return end
  if not record then
    -- (first, so that hiding leaves them alone: the buffer maps them itself)
    record = { kind = kind, keys = set_keys(buf, kind), shadowed = {} }
    records[buf] = record
  end
  vim.list_extend(record.shadowed, hidden_keys.hide(buf, HIDES[kind]))
  vim.list_extend(record.shadowed, hidden_keys.hide_own(buf, HIDES[kind]))
end

local function decorate_all()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then decorate(buf) end
  end
end

--- The key of the action `name` (a name of the key table: "yank", "open", ...), for messages.
---@param name string
---@return string
function M.lhs(name)
  local found = vim.iter(KEYS):find(function(key) return key.name == name end)
  if not found then error(("user.leetcode.keys has no key named %q"):format(name), 2) end
  return found.lhs
end

--- What follows GROUP in the key of the action `name`, for a text that names several keys after naming GROUP
--- once.
---@param name string
---@return string
function M.suffix(name)
  local lhs = M.lhs(name)
  if not vim.startswith(lhs, M.GROUP) then error(("the key named %q is none of %s"):format(name, M.GROUP), 2) end
  return lhs:sub(#M.GROUP + 1)
end

--- leetcode.nvim's `enter` hook: from now on every entry into a LeetCode buffer sets its keys.
function M.on_enter()
  augroup = vim.api.nvim_create_augroup("user_leetcode_keys", { clear = true })
  vim.api.nvim_create_autocmd("BufEnter", { group = augroup, callback = function(ev) decorate(ev.buf) end })
  -- (the menu, the plugin's popups and the views get their filetype after they were entered, or without being
  -- entered)
  vim.api.nvim_create_autocmd("FileType", {
    group = augroup,
    pattern = vim.list_extend({ require("user.leetcode.plugin").filetype() }, buffers.own_filetypes()),
    callback = function(ev) decorate(ev.buf) end,
  })
  -- (unloading clears a buffer's mappings, ours and the shadows: on :bdelete and :bunload too, which leave the buffer
  -- valid, and for an unlisted buffer)
  vim.api.nvim_create_autocmd("BufUnload", { group = augroup, callback = function(ev) records[ev.buf] = nil end })
  decorate_all()
end

--- leetcode.nvim's `question_enter` hook: a problem has just opened, or a language of it. Its solution was entered
--- before leetcode.nvim had registered the problem (lua/leetcode-ui/question.lua, handle_mount), so it was no
--- LeetCode buffer to the BufEnter handler then.
function M.on_problem_open()
  if augroup then decorate_all() end
end

--- leetcode.nvim's `leave` hook: takes the keys and hidden keys out of every buffer that has them. A buffer where
--- that fails does not stop the others; the failures are raised together at the end.
function M.on_leave()
  if augroup then vim.api.nvim_del_augroup_by_id(augroup) end
  augroup = nil
  local failures = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if records[buf] then
      local undone, err = pcall(undecorate, buf)
      if not undone then
        failures[#failures + 1] = ("buffer %d (%s): %s"):format(buf, vim.api.nvim_buf_get_name(buf), err)
      end
    end
  end
  -- (records of buffers wiped without autocommands, which no BufUnload cleared)
  records = {}
  if #failures > 0 then error("LeetCode: some keys could not be taken out of " .. table.concat(failures, "; "), 0) end
end

return M
