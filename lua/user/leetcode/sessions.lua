-- No session is saved while LeetCode runs, whichever tab is current: it would reopen solution files without their
-- problems.
local M = {}

local UNGUARDED = "AstroNvim changed: it no longer saves its sessions in callbacks of the autocommands "
  .. "resession_auto_save, so sessions would be saved while LeetCode runs (lua/user/leetcode/sessions.lua)."

local running = false -- from on_enter to on_leave

--- Makes `autocmds`, the autocommands that save AstroNvim's sessions as Neovim exits (as astrocore's options hold
--- them), do nothing while LeetCode runs. Each autocommand's callback is wrapped, not `sessions.autosave` switched
--- off at :Leet: an :AstroReload would switch that on again. Notifies of an error when there is none to wrap or one
--- has no callback, unless resession.nvim, which does the saving, is disabled.
---@param autocmds table[]?
function M.guard(autocmds)
  if not require("astrocore").is_available "resession.nvim" then return end
  local unguarded = not autocmds or #autocmds == 0
  for _, autocmd in ipairs(autocmds or {}) do
    local save = autocmd.callback
    if save then
      autocmd.callback = function(ev)
        if not running then save(ev) end
      end
    else
      unguarded = true
    end
  end
  if unguarded then vim.notify(UNGUARDED, vim.log.levels.ERROR, { title = "LeetCode" }) end
end

--- leetcode.nvim's `enter` hook.
function M.on_enter() running = true end

--- leetcode.nvim's `leave` hook.
function M.on_leave() running = false end

return M
