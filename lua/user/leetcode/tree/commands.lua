-- The commands of the LeetCode view's keys. neo-tree's own are copied one by one so that nothing else comes with
-- them: no selection (so no visual <Tab>), no file commands.
local cc = require "neo-tree.sources.common.commands"
local plugin = require "user.leetcode.plugin"

local M = {}

local TITLE = "LeetCode problems"
-- (open_problem's outcomes other than "opened")
local LEVELS = { refused = vim.log.levels.WARN, failed = vim.log.levels.ERROR, picker = vim.log.levels.INFO }

local function notify(msg, level) vim.notify(msg, level, { title = TITLE }) end

--- Draws the view again from what is known now.
function M.refresh(state) require("neo-tree.sources.manager").navigate(state) end

--- On a group, expands or collapses it. On an open problem, goes to its solution's window, in its tab; on any other
--- problem, opens it as a LeetCode problem in its row's language (one request to LeetCode), or says why not. The
--- view is then shown in the tab gone to.
function M.open(state)
  local node = state.tree:get_node()
  if not node then return end
  if node.type == "group" then return cc.toggle_node(state) end
  if node.type ~= "problem" then return end
  local problem = node.extra
  if problem.winid then
    -- (closed since the view was drawn)
    if not vim.api.nvim_win_is_valid(problem.winid) then return M.refresh(state) end
    vim.api.nvim_set_current_win(problem.winid)
  else
    local outcome, reason = plugin.open_problem(problem.slug, problem.lang)
    if outcome ~= "opened" then return notify(("%s: %s"):format(node.name, reason), LEVELS[outcome]) end
  end
  require("user.leetcode.tree.view").follow()
end

--- Closes the open problem of the row, as <Leader>x does in its solution (asking first to save its edits).
function M.close_problem(state)
  local node = state.tree:get_node()
  local buf = node and node.type == "problem" and node.extra.bufnr
  if not buf then return notify("Only an open problem can be closed here", vim.log.levels.INFO) end
  -- (closed since the view was drawn: leetcode.nvim may have deleted the buffer)
  if not plugin.is_problem_buffer(buf) then return M.refresh(state) end
  require("user.leetcode.solutions").close(buf)
  -- (the view itself is gone when it was in that problem's tab)
  if require("neo-tree.ui.renderer").window_exists(state) then M.refresh(state) end
end

--- For the keys that would show another source: the view has no other source to show.
function M.nothing() end

M.show_help = cc.show_help
M.close_window = cc.close_window
M.cancel = cc.cancel
M.toggle_node = cc.toggle_node

return M
