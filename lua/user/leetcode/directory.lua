-- The working directory while LeetCode runs: leetcode.nvim's storage directory in LeetCode's tabs, as their tab-local
-- one, and in every other tab what it is without LeetCode. (leetcode.nvim itself changes the global one.)
local buffers = require "user.leetcode.buffers"
local plugin = require "user.leetcode.plugin"

local M = {}

local augroup -- from on_enter to on_leave
local given = {} ---@type table<integer, true> the tab pages that got the directory here

-- Makes the storage directory `tab`'s own, once: a directory the user gives the tab later stays.
local function give(tab)
  if given[tab] then return end
  given[tab] = true
  local home = vim.fn.fnameescape(buffers.home())
  -- (in each window: a tab opened from a window with an :lcd starts with that, and :tcd drops only the current
  -- window's)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    vim.api.nvim_win_call(win, function() vim.cmd.tcd(home) end)
  end
end

-- Takes the storage directory from `tab`, unless the user has given the tab another one.
local function take_back(tab)
  given[tab] = nil
  if not vim.api.nvim_tabpage_is_valid(tab) then return end
  local number = vim.api.nvim_tabpage_get_number(tab)
  -- (getcwd() has symbolic links resolved)
  local is_home = vim.fn.getcwd(-1, number) == vim.uv.fs_realpath(buffers.home())
  if vim.fn.haslocaldir(-1, number) == 1 and is_home then
    vim.api.nvim_win_call(vim.api.nvim_tabpage_get_win(tab), function() vim.cmd "tcd!" end)
  end
end

-- A tab opened from another starts with that one's tab-local directory: a new tab that is none of LeetCode's does not
-- keep it. (A problem's is none yet here: on_problem_open gives it back.)
local function on_new_tab()
  local tab = vim.api.nvim_get_current_tabpage()
  if plugin.tab_kind(tab) then return give(tab) end
  if given[vim.api.nvim_list_tabpages()[vim.fn.tabpagenr "#"]] then take_back(tab) end
end

-- A tab whose problem or menu has closed, and which a window of the user's keeps open, is an ordinary one again.
local function take_back_from_former_tabs()
  for tab in pairs(given) do
    if not plugin.tab_kind(tab) then take_back(tab) end
  end
end

--- leetcode.nvim's `enter` hook, with the menu's tab current.
function M.on_enter()
  plugin.restore_global_directory()
  give(vim.api.nvim_get_current_tabpage())
  augroup = vim.api.nvim_create_augroup("user_leetcode_directory", { clear = true })
  -- (not TabNew: it comes before `:tabedit <file>` has looked the file up, which goes by the directory it was
  -- typed in)
  vim.api.nvim_create_autocmd("TabNewEntered", { group = augroup, callback = function() on_new_tab() end })
  -- (a menu that was closed opens again in a tab of its own, for which leetcode.nvim has no hook)
  vim.api.nvim_create_autocmd("FileType", {
    group = augroup,
    pattern = plugin.filetype(),
    callback = function()
      if plugin.tab_kind(0) == "menu" then give(vim.api.nvim_get_current_tabpage()) end
    end,
  })
  -- (scheduled: the window is still there in WinClosed)
  vim.api.nvim_create_autocmd("WinClosed", {
    group = augroup,
    callback = function() vim.schedule(take_back_from_former_tabs) end,
  })
end

--- leetcode.nvim's `question_enter` hook: a problem has opened in a tab of its own, or a language of it.
function M.on_problem_open()
  for _, problem in ipairs(plugin.open_problems()) do
    give(problem.tabpage)
  end
end

--- leetcode.nvim's `leave` hook. The last one: plugin.keep_directories needs the tab current that exit.lua goes to.
function M.on_leave()
  for tab in pairs(given) do
    take_back(tab)
  end
  -- (a start that failed before on_enter: the global directory is still leetcode.nvim's, whose exit sets it back)
  if not augroup then return end
  vim.api.nvim_del_augroup_by_id(augroup)
  augroup = nil
  plugin.keep_directories()
end

return M
