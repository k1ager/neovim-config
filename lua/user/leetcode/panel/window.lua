-- The panel's window: a split under another window, in which the panel's buffers are swapped. Knows nothing of
-- LeetCode.
local M = {}

-- Applied again after every swap: Neovim keeps some of a window's options per buffer shown in it.
local OPTIONS = {
  -- (no :b, picker or other plugin puts another buffer here: E1513)
  winfixbuf = true,
  -- (opening, closing or equalising other windows leaves the height alone)
  winfixheight = true,
  number = false,
  relativenumber = false,
  signcolumn = "no",
  statuscolumn = "",
  foldcolumn = "0",
  colorcolumn = "",
  spell = false,
  -- (a value's box is ColorColumn, which is CursorLine's colour in astrotheme: it would vanish on the cursor's line)
  cursorline = false,
  wrap = true,
  linebreak = true,
  -- a testcase's trailing spaces are sent as they are, so they show
  list = true,
  listchars = "trail:\194\183,tab:\194\187 ,nbsp:\226\144\163",
  -- as the description's window (leetcode.nvim's lua/leetcode-ui/split/description.lua)
  winhighlight = "Normal:NormalFloat",
}

local function apply_options(win)
  for name, value in pairs(OPTIONS) do
    vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
  end
end

--- Opens a window of `height` lines that shows `buf` under the window `above`, in that window's tab, without
--- moving the focus. Returns nil when Neovim has no room for it.
---@param above integer
---@param buf integer
---@param height integer
---@return integer? win
function M.open(above, buf, height)
  local opened, win = pcall(vim.api.nvim_open_win, buf, false, { win = above, split = "below", height = height })
  if not opened then
    -- (anything else is a fault of this code, not a small screen)
    if not tostring(win):find("E36:", 1, true) then error(win, 0) end
    return nil
  end
  apply_options(win)
  return win
end

--- Shows `buf` in the panel window `win`.
---@param win integer
---@param buf integer
function M.show(win, buf)
  vim.api.nvim_set_option_value("winfixbuf", false, { win = win, scope = "local" })
  vim.api.nvim_win_set_buf(win, buf)
  apply_options(win)
end

--- Sets the winbar of `win` to `text`, a statusline format.
---@param win integer
---@param text string
function M.set_winbar(win, text) vim.api.nvim_set_option_value("winbar", text, { win = win, scope = "local" }) end

--- Closes `win`, when it is still there.
---@param win integer
function M.close(win)
  if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
end

return M
