-- A LeetCode tab's "anchor" is the window that makes it one: a problem's solution window, or the menu's. Windows that
-- are not leetcode.nvim's can stand beside it, neo-tree's (lua/user/leetcode/tree/) and the debugger's (debug.lua),
-- and they never outlive it: a tab with only such windows left is no use, and neo-tree's close_if_last_window (on in
-- AstroNvim), which looks only at the current tab when a window closes, then quits (q!) whatever window is current, or
-- splits a modified buffer into that tab. With neo-tree's windows gone first it never acts on a LeetCode tab:
-- on_win_closed (made at startup, so before neo-tree's handler) and before_closing see to that.
-- Required at startup: it requires the owners of those windows only inside functions, and outside LeetCode it loads
-- nothing.
local plugin = require "user.leetcode.plugin"

local M = {}

--- The group of the cleanup's autocommands (lua/plugins/leetcode.lua makes them).
M.AUGROUP = "leetcode_tree_cleanup"
-- The group of neo-tree's WinClosed handler for close_if_last_window (neo-tree's plugin/neo-tree.lua).
local NEO_TREE_AUGROUP = "NeoTree"

local function view() return require "user.leetcode.tree.view" end
local function debugger() return require "user.leetcode.localrun.debug" end

local function is_float(win) return vim.api.nvim_win_get_config(win).relative ~= "" end
local function is_extra(win) return view().is_tree(win) or debugger().is_window(win) end

-- Whether `win` makes its tab a LeetCode tab: the menu's own window, or an open problem's solution window.
local function is_anchor(win)
  if win == plugin.menu_window() then return true end
  return vim.iter(plugin.open_problems()):any(function(problem) return problem.winid == win end)
end

-- Whether something in `tab` has to go with its anchor.
local function has_extras(tab)
  return debugger().has_session(tab) or vim.iter(vim.api.nvim_tabpage_list_wins(tab)):any(is_extra)
end

local function close_extras(tab)
  view().close_trees(tab)
  debugger().close(tab)
end

--- Whether the cleanup's WinClosed autocommand runs before neo-tree's, as the Problems view needs, or neo-tree has
--- none. Neovim runs an event's autocommands in the order they were made, and lists them in that order; AstroNvim
--- makes the cleanup's again on :AstroReload, after neo-tree's.
---@return boolean
function M.cleanup_runs_first()
  local mine, theirs
  for i, autocmd in ipairs(vim.api.nvim_get_autocmds { event = "WinClosed" }) do
    if autocmd.group_name == M.AUGROUP then mine = mine or i end
    if autocmd.group_name == NEO_TREE_AUGROUP then theirs = theirs or i end
  end
  return mine ~= nil and (theirs == nil or mine < theirs)
end

-- Before the anchor `win` closes: when its tab is current and only extras (and floating windows) are there beside it,
-- closes them now (from inside WinClosed that would abort the command with E855).
local function before_closing(win)
  local tab = vim.api.nvim_win_get_tabpage(win)
  if tab ~= vim.api.nvim_get_current_tabpage() then return end
  for _, other in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if other ~= win and not is_float(other) and not is_extra(other) then return end
  end
  close_extras(tab)
end

--- For solutions.close, once it is certain that `buf`, an open problem's solution, closes: before_closing for its
--- window.
---@param buf integer
function M.before_problem_closes(buf)
  local problem = vim.iter(plugin.open_problems()):find(function(open) return open.bufnr == buf end)
  if problem then before_closing(problem.winid) end
end

--- WinClosed of every window: when `win` is an anchor, closes the extras of its tab, and draws the Problems view of
--- the current tab again (closing another tab enters no buffer here, so the closed problem's row would stay).
--- Returns after one check unless leetcode.nvim is loaded.
---@param win integer
function M.on_win_closed(win)
  if vim.v.exiting ~= vim.NIL or not plugin.loaded() or not vim.api.nvim_win_is_valid(win) then return end
  local tab = vim.api.nvim_win_get_tabpage(win)
  local extras_there, tree_here = has_extras(tab), view().has_tree(vim.api.nvim_get_current_tabpage())
  if not (extras_there or tree_here) or not is_anchor(win) then return end
  if extras_there then close_extras(tab) end
  if tree_here then require("user.leetcode.tree").redraw_soon() end
end

--- QuitPre (:q, :wq, :x, ZZ, <C-w>q): before_closing when the current window is an anchor.
function M.on_quit_pre()
  if vim.v.exiting ~= vim.NIL or not plugin.loaded() then return end
  local win = vim.api.nvim_get_current_win()
  if has_extras(vim.api.nvim_get_current_tabpage()) and is_anchor(win) then before_closing(win) end
end

return M
