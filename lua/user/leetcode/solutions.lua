-- What becomes of a problem's solution file: written when its window closes, closed with a question to save,
-- reset to LeetCode's template after a question. The write runs on BufHidden, which comes before
-- leetcode.nvim's scheduled delete of the buffer.
local buffers = require "user.leetcode.buffers"
local plugin = require "user.leetcode.plugin"

local M = {}

local augroup -- from on_enter to on_leave

--- Writes the solution `buf` to its file when it is modified, without format-on-save or any other write hook.
--- Raises when it cannot be written.
---@param buf integer
function M.write(buf)
  vim.api.nvim_buf_call(buf, function() vim.cmd "silent noautocmd update" end)
end

-- Writes `buf` when it is a modified solution, before leetcode.nvim deletes it. Not while Neovim quits: its own
-- checks decide then.
local function save(buf)
  if vim.v.exiting ~= vim.NIL or not vim.bo[buf].modified or buffers.kind(buf) ~= "solution" then return end
  local written, err = pcall(M.write, buf)
  if written then return end
  local what_now = plugin.is_problem_buffer(buf)
      and "as its window closed: %s. leetcode.nvim deletes the buffer now, so these edits are lost."
    or "as it was hidden: %s. Its edits stay in the buffer, unsaved."
  vim.notify(
    ("LeetCode: could not save %s " .. what_now):format(vim.api.nvim_buf_get_name(buf), err),
    vim.log.levels.ERROR
  )
end

--- leetcode.nvim's `enter` hook: from now on a modified solution is written when its window closes.
function M.on_enter()
  augroup = vim.api.nvim_create_augroup("user_leetcode_solutions", { clear = true })
  vim.api.nvim_create_autocmd("BufHidden", { group = augroup, callback = function(ev) save(ev.buf) end })
end

--- leetcode.nvim's `leave` hook, after the plugin has closed the problems (and so their solutions were written).
function M.on_leave()
  if augroup then vim.api.nvim_del_augroup_by_id(augroup) end
  augroup = nil
end

-- Asks whether to save the edits of the solution `buf`, and does so. Returns whether it may close now: not after
-- Cancel, nor when it could not be saved.
local function settle_edits(buf)
  if not vim.bo[buf].modified then return true end
  local name = vim.api.nvim_buf_get_name(buf)
  local answer = vim.fn.confirm(('Save changes to "%s"?'):format(name), "&Yes\n&No\n&Cancel", 1, "Question")
  if answer == 2 then
    -- (else its write as the window closes would save them)
    vim.bo[buf].modified = false
  elseif answer == 1 then
    local written, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd.update { mods = { confirm = true } } end)
    if not written then
      vim.notify(("LeetCode: could not save %s: %s"):format(name, err), vim.log.levels.ERROR)
      return false
    end
  end
  return not vim.bo[buf].modified
end

--- Closes the problem whose solution is `buf`, from any tab, asking first whether to save its edits (Cancel keeps
--- it open, as it is). The one way to close a problem.
---@param buf integer
function M.close(buf)
  if buffers.kind(buf) ~= "solution" then
    error(("LeetCode: buffer %d is no open problem's solution"):format(buf), 2)
  end
  if not settle_edits(buf) then return end
  require("user.leetcode.localrun.anchor").before_problem_closes(buf)
  -- (Neovim closes the solution's window, wherever it is; leetcode.nvim then closes the rest of the problem)
  vim.cmd.bdelete { args = { buf } }
end

--- Resets the code of the current tab's problem to LeetCode's template, after a question (undo: `u`).
function M.reset()
  vim.ui.select({ "No", "Yes" }, { prompt = "Reset the code to LeetCode's template?" }, function(answer)
    if answer == "Yes" then vim.cmd "Leet reset" end
  end)
end

return M
