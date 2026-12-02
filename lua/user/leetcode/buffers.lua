-- Which LeetCode buffer a buffer is, and where leetcode.nvim keeps the solutions (lua/plugins/leetcode.lua sets
-- its storage directory to `home()`). Asking before the first :Leet loads nothing: no buffer is a LeetCode buffer
-- then.
local plugin = require "user.leetcode.plugin"

local M = {}

--- leetcode.nvim's storage directory, where the solution files are: the one place for that path.
---@return string
function M.home() return vim.fs.normalize(vim.fn.stdpath "data" .. "/leetcode") end

--- Whether `path` is a solution file: directly in `home()`, with a name leetcode.nvim gives solutions. Requires
--- leetcode.nvim's language list (plugin.parse_solution_name).
---@param path string
---@return boolean
function M.is_solution_file(path)
  path = vim.fs.normalize(path)
  return vim.fs.dirname(path) == M.home() and plugin.parse_solution_name(vim.fs.basename(path)) ~= nil
end

-- Whether a window of a problem tab leetcode.nvim knows shows `buf`.
local function in_problem_tab(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if plugin.tab_kind(vim.api.nvim_win_get_tabpage(win)) == "problem" then return true end
  end
  return false
end

--- The filetypes of this configuration's own LeetCode buffers: the testcase panel's and the views'.
---@return string[]
function M.own_filetypes() return { require("user.leetcode.panel").FILETYPE, require("user.leetcode.pane").FILETYPE } end

--- What `buf` (0: the current one) is to LeetCode: "menu"; "pane" for every other buffer of leetcode.nvim's own
--- (description, info and its other popups) and for the testcase panel's and the views', which one policy
--- serves; "solution" for a solution file shown in a problem tab; nil for any other buffer. A solution file in a
--- normal tab is no LeetCode buffer, and neither is a problem's solution in the moment leetcode.nvim opens it,
--- before it has registered the problem.
---@param buf integer
---@return "solution"|"pane"|"menu"|nil
function M.kind(buf)
  if not plugin.loaded() then return nil end
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  if buf == plugin.menu_buffer() then return "menu" end
  local filetype = vim.bo[buf].filetype
  if filetype == plugin.filetype() or vim.tbl_contains(M.own_filetypes(), filetype) then return "pane" end
  local name = vim.api.nvim_buf_get_name(buf)
  if vim.bo[buf].buftype == "" and name ~= "" and M.is_solution_file(name) and in_problem_tab(buf) then
    return "solution"
  end
end

return M
