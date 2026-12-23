-- Which tree \ shows, and where the LeetCode view goes: the Problems view in a LeetCode tab, neo-tree's Files
-- elsewhere.
--
-- The view never outlives the window that makes its tab a LeetCode tab, its "anchor" (a problem's solution window, or
-- the menu's): neo-tree's close_if_last_window (on in AstroNvim) looks only at the current tab when a window closes,
-- and then quits (q!) whatever window is current, or splits a modified buffer into that tab. With the view gone
-- first it never acts on a LeetCode tab: close_all_trees, on_win_closed (made at startup, so before neo-tree's
-- handler) and before_anchor_closes see to that.
-- Required at startup: it requires neo-tree only inside functions, and outside LeetCode it loads neither neo-tree
-- nor leetcode.nvim.
local plugin = require "user.leetcode.plugin"

local M = {}

--- The group of the cleanup's autocommands (lua/plugins/leetcode.lua makes them).
M.AUGROUP = "leetcode_tree_cleanup"
-- The group of neo-tree's WinClosed handler for close_if_last_window (neo-tree's plugin/neo-tree.lua).
local NEO_TREE_AUGROUP = "NeoTree"

local REFUSED = "The Problems view does not open after the configuration was reloaded: it could no longer be "
  .. "closed safely with its problem. Restart Neovim to use it."

local function is_tree(win) return vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "neo-tree" end
local function is_float(win) return vim.api.nvim_win_get_config(win).relative ~= "" end
local function source_name() return require("user.leetcode.tree").name end

local function has_tree(tab) return vim.iter(vim.api.nvim_tabpage_list_wins(tab)):any(is_tree) end

-- Whether `win` makes its tab a LeetCode tab: the menu's own window, or an open problem's solution window.
local function is_anchor(win)
  if win == plugin.menu_window() then return true end
  return vim.iter(plugin.open_problems()):any(function(problem) return problem.winid == win end)
end

--- Whether the cleanup's WinClosed autocommand runs before neo-tree's, as the view needs, or neo-tree has none.
--- Neovim runs an event's autocommands in the order they were made, and lists them in that order; AstroNvim makes
--- the cleanup's again on :AstroReload, after neo-tree's.
---@return boolean
function M.cleanup_runs_first()
  local mine, theirs
  for i, autocmd in ipairs(vim.api.nvim_get_autocmds { event = "WinClosed" }) do
    if autocmd.group_name == M.AUGROUP then mine = mine or i end
    if autocmd.group_name == NEO_TREE_AUGROUP then theirs = theirs or i end
  end
  return mine ~= nil and (theirs == nil or mine < theirs)
end

-- Whether the view may open now; says why not when it may not.
local function may_open()
  if M.cleanup_runs_first() then return true end
  vim.notify(REFUSED, vim.log.levels.WARN, { title = "LeetCode problems" })
  return false
end

local function view_shown()
  return vim
    .iter(vim.api.nvim_tabpage_list_wins(0))
    :any(function(win) return vim.b[vim.api.nvim_win_get_buf(win)].neo_tree_source == source_name() end)
end

--- \: shows or hides the Problems view in a LeetCode tab, and neo-tree's Files (as :Neotree toggle) elsewhere.
function M.toggle()
  local command = require "neo-tree.command"
  if not plugin.tab_kind(0) then return command.execute { toggle = true } end
  if view_shown() or may_open() then command.execute { toggle = true, source = source_name(), selector = false } end
end

--- Shows the view in the current tab, leaving the focus where it is.
function M.follow()
  if may_open() then
    require("neo-tree.command").execute { action = "show", source = source_name(), selector = false }
  end
end

--- Closes every neo-tree window in `tab`, whichever its source: the tab is going.
---@param tab integer
function M.close_trees(tab)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    -- (a window closed with the tab, or by closing an earlier one, is gone already)
    if vim.api.nvim_win_is_valid(win) and is_tree(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local per_window = vim.b[buf].neo_tree_position == "current"
      local state =
        require("neo-tree.sources.manager").get_state(vim.b[buf].neo_tree_source, tab, per_window and win or nil)
      -- (neo-tree's own close keeps its state right: no window, no buffer)
      require("neo-tree.ui.renderer").close(state, false)
    end
  end
end

--- Closes the trees of every LeetCode tab.
function M.close_all_trees()
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if vim.api.nvim_tabpage_is_valid(tab) and plugin.tab_kind(tab) then M.close_trees(tab) end
  end
end

--- Before the anchor `win` closes: when its tab is current and only trees (and floating windows) are there beside
--- it, closes the trees now (from inside WinClosed that would abort the command with E855).
---@param win integer
function M.before_anchor_closes(win)
  local tab = vim.api.nvim_win_get_tabpage(win)
  if tab ~= vim.api.nvim_get_current_tabpage() then return end
  for _, other in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if other ~= win and not is_float(other) and not is_tree(other) then return end
  end
  M.close_trees(tab)
end

--- solutions.close's first step, before it deletes `buf`, an open problem's solution: before_anchor_closes for its
--- window.
---@param buf integer
function M.before_problem_closes(buf)
  local problem = vim.iter(plugin.open_problems()):find(function(open) return open.bufnr == buf end)
  if problem then M.before_anchor_closes(problem.winid) end
end

--- WinClosed of every window: when `win` is an anchor, closes the trees of its tab, and draws the view of the
--- current tab again (closing another tab enters no buffer here, so the closed problem's row would stay). Returns
--- after one check unless leetcode.nvim is loaded.
---@param win integer
function M.on_win_closed(win)
  if vim.v.exiting ~= vim.NIL or not plugin.loaded() or not vim.api.nvim_win_is_valid(win) then return end
  local tab = vim.api.nvim_win_get_tabpage(win)
  local tree_there, tree_here = has_tree(tab), has_tree(vim.api.nvim_get_current_tabpage())
  if not (tree_there or tree_here) or not is_anchor(win) then return end
  if tree_there then M.close_trees(tab) end
  if tree_here then require("user.leetcode.tree").redraw_soon() end
end

--- QuitPre (:q, :wq, :x, ZZ, <C-w>q): before_anchor_closes when the current window is an anchor.
function M.on_quit_pre()
  if vim.v.exiting ~= vim.NIL or not plugin.loaded() then return end
  local win = vim.api.nvim_get_current_win()
  if has_tree(vim.api.nvim_get_current_tabpage()) and is_anchor(win) then M.before_anchor_closes(win) end
end

--- leetcode.nvim's `enter` hook: every view goes before leetcode.nvim closes its problems as it is left.
function M.on_enter() plugin.add_close_all_hook(M.close_all_trees) end

--- leetcode.nvim's `leave` hook.
function M.on_leave() plugin.remove_close_all_hook(M.close_all_trees) end

return M
