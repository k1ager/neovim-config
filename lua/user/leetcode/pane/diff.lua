-- A submission's code beside the solution's, in Neovim's diff mode: the left window shows a read-only copy of
-- the solution with the submission's code in place of its own, so that the two differ only where the code
-- does, and `do` in the solution takes a change from the submission. Diff mode is a state of both windows: it
-- is ended on every way out of the view.
local languages = require "user.leetcode.pane.languages"
local pane = require "user.leetcode.pane"
local plugin = require "user.leetcode.plugin"

local M = {}

local function diff_off(win)
  if win and vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_call(win, function() vim.cmd "diffoff" end) end
end

--- Shows the diff of the submission `id` (digits), whose code is `code`, against the solution of `problem`;
--- `back` shows what the diff was opened from. Says why not, and shows nothing, when the solution has no whole
--- code section.
---@param problem user.leetcode.OpenProblem
---@param id string
---@param code string[]
---@param back fun()
function M.open(problem, id, code, back)
  local tabpage, solution = problem.tabpage, problem.winid
  local lines, reason = plugin.solution_with(tabpage, code)
  if not lines then return pane.tell(reason) end
  local key = "diff:" .. id
  local language = languages.find(problem.lang)
  local augroup = vim.api.nvim_create_augroup(("user_leetcode_diff_%d"):format(tabpage), { clear = true })
  pane.show(tabpage, {
    key = key,
    id = "submissions",
    item = true,
    lines = lines,
    parser = language and language.parser or nil,
    -- (the id is digits: queries.lua reads no other)
    winbar = ("%%#TabLineSel# Diff %%#TabLine# submission %s | your code · q leaves %%#TabLineFill#"):format(id),
    back = back,
    keys = { q = { back, desc = "Leave the diff" } },
    shown = function(win, buf)
      for _, side in ipairs { win, solution } do
        vim.api.nvim_win_call(side, function() vim.cmd "diffthis" end)
      end
      -- The copy went without the view being left (its window closed, the problem closed).
      vim.api.nvim_create_autocmd("BufWipeout", {
        group = augroup,
        buffer = buf,
        once = true,
        callback = function()
          diff_off(solution)
          pcall(vim.api.nvim_del_augroup_by_id, augroup)
        end,
      })
      -- Another language of the problem takes the solution's window: the diff would be of two languages.
      vim.api.nvim_create_autocmd("BufWinLeave", {
        group = augroup,
        buffer = problem.bufnr,
        once = true,
        callback = function()
          vim.schedule(function()
            local now = pane.shown(tabpage)
            if now and now.view.key == key then pane.show_description(tabpage) end
          end)
        end,
      })
    end,
    on_hide = function()
      diff_off(plugin.description_window(tabpage))
      diff_off(solution)
    end,
  }, true)
end

return M
