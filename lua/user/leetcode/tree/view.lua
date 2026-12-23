-- Which tree \ shows, and where the LeetCode view goes: the Problems view in a LeetCode tab, neo-tree's Files
-- elsewhere. The view never outlives its tab's problem or menu (lua/user/leetcode/localrun/anchor.lua says why and
-- how).
-- Required at startup: it requires neo-tree only inside functions, and outside LeetCode it loads neither neo-tree
-- nor leetcode.nvim.
local anchor = require "user.leetcode.localrun.anchor"
local plugin = require "user.leetcode.plugin"

local M = {}

--- What lua/plugins/leetcode.lua makes autocommands of.
M.AUGROUP, M.on_win_closed, M.on_quit_pre = anchor.AUGROUP, anchor.on_win_closed, anchor.on_quit_pre

local REFUSED = "The Problems view does not open after the configuration was reloaded: it could no longer be "
  .. "closed safely with its problem. Restart Neovim to use it."

--- Whether `win` is a neo-tree window.
---@param win integer
---@return boolean
function M.is_tree(win) return vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "neo-tree" end

--- Whether `tab` has a neo-tree window.
---@param tab integer
---@return boolean
function M.has_tree(tab) return vim.iter(vim.api.nvim_tabpage_list_wins(tab)):any(M.is_tree) end

local function source_name() return require("user.leetcode.tree").name end

-- Whether the view may open now; says why not when it may not.
local function may_open()
  if anchor.cleanup_runs_first() then return true end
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
    if vim.api.nvim_win_is_valid(win) and M.is_tree(win) then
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

--- leetcode.nvim's `enter` hook: every view goes before leetcode.nvim closes its problems as it is left.
function M.on_enter() plugin.add_close_all_hook(M.close_all_trees) end

--- leetcode.nvim's `leave` hook.
function M.on_leave() plugin.remove_close_all_hook(M.close_all_trees) end

return M
