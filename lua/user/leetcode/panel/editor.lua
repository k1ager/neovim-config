-- The panel's buffers: one per testcase, edited as any text, with each line's label and what is wrong with it drawn
-- beside it; the raw form of all cases; and the read-only result. The marks are drawn from the lines' numbers
-- after every change of the text, whatever made it (typing, undo, a paste, this configuration): extmarks placed
-- once drift under `dd` and undo, and two labels end up on one line.
local render = require "user.leetcode.panel.render"

local M = {}

local NS = vim.api.nvim_create_namespace "user_leetcode_panel"

---@class user.leetcode.panel.Look how an editable buffer is drawn
---@field shape user.leetcode.panel.Shape
---@field source boolean the buffer holds every case (their raw form), not one
---@field hint string a line under the text that names the keys

local looks = {} ---@type table<integer, user.leetcode.panel.Look> by editable buffer
-- By buffer: a line a run refused and why, shown until the buffer changes.
local flags = {} ---@type table<integer, { row: integer, text: string }>
local redraw_due = {} ---@type table<integer, boolean> by buffer: a redraw is scheduled

-- A buffer that belongs to no file, cannot be written, is not listed and is kept while hidden, holding `lines`
-- without an undo step back to empty. Not 'buftype' nofile: AstroNvim maps `q` to :close in those.
local function scratch(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nowrite"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  -- (the text is LeetCode's or goes to it: no line of it is an option for Neovim)
  vim.bo[buf].modeline = false
  vim.b[buf].completion = false
  vim.b[buf].snacks_indent = false
  local undolevels = vim.api.nvim_get_option_value("undolevels", { scope = "global" })
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = undolevels
  -- With the buffer current: heirline's FileType handler sets the winbar of the current window, taking it for the
  -- buffer's.
  vim.api.nvim_buf_call(buf, function() vim.bo[buf].filetype = require("user.leetcode.panel").FILETYPE end)
  return buf
end

local function is_blank(line) return line:match "^%s*$" ~= nil end

local function note(text) return { { "  " .. text, "LeetPanelProblem" } } end

-- The marks of one case: a label before each value and a box under it, and what a run would refuse.
local function draw_case(buf, lines, look)
  local shape = look.shape
  local below = {}
  for i, line in ipairs(lines) do
    local row = i - 1
    local label = shape.labels and shape.labels[i]
    if label then
      vim.api.nvim_buf_set_extmark(buf, NS, row, 0, {
        virt_text = { { render.label(shape.labels, i), "LeetPanelLabel" } },
        virt_text_pos = "inline",
        right_gravity = false,
      })
    end
    local problem
    if shape.lines and i > shape.lines then
      problem = ("extra line: a case has %d"):format(shape.lines)
    elseif is_blank(line) then
      problem = "empty"
    end
    vim.api.nvim_buf_set_extmark(buf, NS, row, 0, {
      -- (to the start of the next line, which the last line does not have: not strict)
      end_row = row + 1,
      strict = false,
      hl_group = "LeetPanelValue",
      hl_eol = true,
      virt_text = problem and note(problem) or nil,
      virt_text_pos = "eol",
    })
  end
  for i = #lines + 1, shape.lines or 0 do
    local label = shape.labels and render.label(shape.labels, i) or ""
    below[#below + 1] = { { label, "LeetPanelLabel" }, { "missing", "LeetPanelProblem" } }
  end
  return below
end

-- The marks of the raw form: "Case N" at each case's first line.
local function draw_source(buf, lines, look)
  local per_case = look.shape.lines
  if not per_case then return end
  local seen = 0
  for i, line in ipairs(lines) do
    if not is_blank(line) then
      if seen % per_case == 0 then
        vim.api.nvim_buf_set_extmark(buf, NS, i - 1, 0, {
          virt_text = { { ("  Case %d"):format(seen / per_case + 1), "LeetPanelHint" } },
          virt_text_pos = "eol",
        })
      end
      seen = seen + 1
    end
  end
end

--- Draws the marks of the editable buffer `buf` from its lines as they are now.
---@param buf integer
function M.redraw(buf)
  local look = looks[buf]
  if not look or not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local below = {}
  if look.source then
    draw_source(buf, lines, look)
  else
    below = draw_case(buf, lines, look)
  end
  local flag = flags[buf]
  if flag and flag.row <= #lines then
    vim.api.nvim_buf_set_extmark(buf, NS, flag.row - 1, 0, { virt_text = note(flag.text), virt_text_pos = "eol" })
  end
  vim.list_extend(below, { { { "" } }, { { look.hint, "LeetPanelHint" } } })
  vim.api.nvim_buf_set_extmark(buf, NS, #lines - 1, 0, { virt_lines = below })
end

--- A new editable buffer that holds `lines`, drawn as `look` says and again after every change.
---@param lines string[]
---@param look user.leetcode.panel.Look
---@return integer buf
function M.new(lines, look)
  local buf = scratch(lines)
  looks[buf] = look
  vim.api.nvim_buf_attach(buf, false, {
    -- (Neovim calls this while it changes the text: the marks are drawn once it is done, once for a change of
    -- many steps)
    on_lines = function()
      flags[buf] = nil
      if redraw_due[buf] then return end
      redraw_due[buf] = true
      vim.schedule(function()
        redraw_due[buf] = nil
        M.redraw(buf)
      end)
    end,
    on_detach = function()
      looks[buf], flags[buf] = nil, nil
    end,
  })
  M.redraw(buf)
  return buf
end

--- The lines of `buf`.
---@param buf integer
---@return string[]
function M.lines(buf) return vim.api.nvim_buf_get_lines(buf, 0, -1, false) end

--- Adds `lines` at the end of the editable buffer `buf`, as one change that `u` takes back.
---@param buf integer
---@param lines string[]
function M.append(buf, lines) vim.api.nvim_buf_set_lines(buf, -1, -1, false, lines) end

--- Says `text` at the end of line `row` (from 1) of the editable buffer `buf`, until the buffer changes.
---@param buf integer
---@param row integer
---@param text string
function M.flag(buf, row, text)
  flags[buf] = { row = row, text = text }
  M.redraw(buf)
end

--- A new buffer for results, which only set_result changes.
---@return integer buf
function M.new_result()
  local buf = scratch {}
  vim.bo[buf].modifiable = false
  return buf
end

--- Makes `lines`, with the highlights `marks`, the text of the result buffer `buf`.
---@param buf integer
---@param lines string[]
---@param marks user.leetcode.panel.Mark[]
function M.set_result(buf, lines, marks)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  for _, mark in ipairs(marks) do
    local to_end = mark.end_col == -1
    vim.api.nvim_buf_set_extmark(buf, NS, mark.row, mark.col, {
      end_row = to_end and mark.row + 1 or mark.row,
      end_col = to_end and 0 or mark.end_col,
      strict = false,
      hl_group = mark.group,
      -- (a value's box runs to the window's edge, as the website's)
      hl_eol = to_end and mark.group == "LeetPanelValue",
      priority = mark.over and 200 or 100,
    })
  end
end

--- Wipes the panel buffer `buf`, when it is still there.
---@param buf integer
function M.wipe(buf)
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
end

return M
