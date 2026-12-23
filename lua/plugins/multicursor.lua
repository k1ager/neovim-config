-- Keys for Neovim's multiple cursors (:help multicursor). <M-j>/<M-k> add a cursor on the line below/above all
-- the cursors there are (a count adds that many), from Visual mode after one on every line of the selection.
-- <Esc> in normal mode takes them away: Neovim's own key for that, <C-l>, moves to the right split here.

-- Neovim's cursors are the extmarks of this namespace: setting one adds a cursor (:help mcursor-api)
local CURSORS = vim.api.nvim_create_namespace "nvim.multicursor"

--- Adds a cursor on the next line in `direction` (1 is down, -1 up), `count` times. The real cursor goes there
--- as j or k would take it, with their goal column, and leaves a cursor where it was.
local function add(direction, count)
  local goal = vim.fn.getcurpos()[5]
  local added = false
  for _ = 1, count do
    local at = vim.api.nvim_win_get_cursor(0)
    local edge = at[1]
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, CURSORS, 0, -1, {})) do
      edge = direction > 0 and math.max(edge, mark[2] + 1) or math.min(edge, mark[2] + 1)
    end
    local lnum = edge + direction
    if lnum < 1 or lnum > vim.api.nvim_buf_line_count(0) then break end
    vim.api.nvim_buf_set_extmark(0, CURSORS, at[1] - 1, at[2], {})
    -- (virtcol2col() gives 0 on an empty line)
    vim.fn.cursor { lnum, math.max(1, vim.fn.virtcol2col(0, lnum, goal)), 0, goal }
    added = true
  end
  -- a motion moves every cursor from now on, not only the real one
  if added then vim.bo.follow = true end
end

--- Puts a cursor on every line of the selection (:help v_Q), then adds as `add` does.
local function add_from_selection(direction)
  -- (read before Q, which is a command of its own and has no count)
  local count = vim.v.count1
  vim.cmd.normal { "Q", bang = true }
  add(direction, count)
end

local function clear()
  vim.api.nvim_buf_clear_namespace(0, CURSORS, 0, -1)
  -- (Neovim leaves 'follow' on, and the real cursor is the only one left to follow)
  vim.bo.follow = false
end

---@type LazySpec
return {
  "AstroNvim/astrocore",
  ---@type AstroCoreOpts
  opts = {
    mappings = {
      n = {
        ["<M-j>"] = { function() add(1, vim.v.count1) end, desc = "Add cursor below" },
        ["<M-k>"] = { function() add(-1, vim.v.count1) end, desc = "Add cursor above" },
        ["<Esc>"] = { clear, desc = "Clear cursors" },
      },
      x = {
        ["<M-j>"] = { function() add_from_selection(1) end, desc = "Cursor on every line and one below" },
        ["<M-k>"] = { function() add_from_selection(-1) end, desc = "Cursor on every line and one above" },
      },
    },
  },
}
