-- Where :Leet exit (and the menu's Exit) leaves you. Neovim never quits: plugin.never_standalone makes
-- leetcode.nvim always start in a tab of its own, so that its exit closes its tabs instead of running `qa!`.
local buffers = require "user.leetcode.buffers"
local plugin = require "user.leetcode.plugin"

local M = {}

-- Whether `tabpage` outlives LeetCode: it has a window that is none of LeetCode's (the menu, the descriptions and
-- the consoles, which leetcode.nvim closes after the leave hooks; it has closed the solutions' windows before).
local function outlives_leetcode(tabpage)
  if not (tabpage and vim.api.nvim_tabpage_is_valid(tabpage)) then return false end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    if vim.api.nvim_win_get_config(win).relative == "" and buffers.kind(vim.api.nvim_win_get_buf(win)) == nil then
      return true
    end
  end
  return false
end

--- leetcode.nvim's `enter` hook: nothing to do, plugin.never_standalone notes the tab :Leet was run from.
function M.on_enter() end

--- leetcode.nvim's `leave` hook, which runs after the plugin has closed the problems and before it closes its
--- other windows: makes the tab :Leet was run from current, or the first other tab that outlives LeetCode, or a
--- new tab that shows the dashboard once LeetCode's windows are gone.
function M.on_leave()
  local start = plugin.start_tab()
  local target = outlives_leetcode(start) and start or vim.iter(vim.api.nvim_list_tabpages()):find(outlives_leetcode)
  if target then return vim.api.nvim_set_current_tabpage(target) end
  -- (with no tab of its own left, leetcode.nvim's close of its last window would fail: E444)
  vim.cmd "0tabnew"
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  -- (on the next turn of the loop: after leetcode.nvim's scheduled closes, which come before)
  vim.schedule(function()
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
      require("snacks").dashboard.open { buf = buf, win = win }
    end
  end)
end

return M
