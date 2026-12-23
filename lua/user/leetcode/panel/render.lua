-- How the testcase panel looks: a result's model as lines and highlight marks, the winbar's text, and the
-- highlight groups. The winbar is made of fixed words, integers and the names of these groups only: no text of
-- LeetCode's or the user's reaches it, so nothing can put a `%` item there. Apart from define_highlights, loads in
-- a Neovim without the configuration (tests/leetcode_cases.lua).
local result = require "user.leetcode.panel.result"

local M = {}

-- The groups and what each is by default: a link, or the colour of another group in bold (a link cannot add
-- bold). A colourscheme or the user may define any of them.
local LINKS = {
  LeetPanelTab = "TabLine",
  LeetPanelTabSel = "TabLineSel",
  LeetPanelCase = "TabLine",
  LeetPanelCaseSel = "TabLineSel",
  LeetPanelCaseOk = "leetcode_case_ok",
  LeetPanelCaseErr = "leetcode_case_err",
  LeetPanelCaseOkSel = "leetcode_case_focus_ok",
  LeetPanelCaseErrSel = "leetcode_case_focus_err",
  LeetPanelHeading = "leetcode_header",
  LeetPanelLabel = "Comment",
  LeetPanelValue = "leetcode_code",
  LeetPanelDiffOut = "DiffDelete",
  LeetPanelDiffExp = "DiffAdd",
  LeetPanelProblem = "DiagnosticError",
  LeetPanelHint = "Comment",
  LeetPanelWaiting = "Comment",
}
local BOLD_AS = {
  LeetPanelAccepted = "DiagnosticOk",
  LeetPanelFailed = "DiagnosticError",
}

--- Defines the panel's highlight groups where nothing else has (again after a colourscheme, which clears them).
function M.define_highlights()
  for group, target in pairs(LINKS) do
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end
  for group, source in pairs(BOLD_AS) do
    local fg = vim.api.nvim_get_hl(0, { name = source, link = false }).fg
    vim.api.nvim_set_hl(0, group, { fg = fg, bold = true, default = true })
  end
end

---@class user.leetcode.panel.Mark a highlight in a buffer
---@field row integer counted from 0
---@field col integer
---@field end_col integer -1: to the end of the line
---@field group string
---@field over boolean? drawn over the other marks of its place

local KIND_WORDS = { run = "Run", submission = "Submission", ["local"] = "Local run" }
local VERDICT_GROUPS = { accepted = "LeetPanelAccepted", waiting = "LeetPanelWaiting", ["local"] = "LeetPanelWaiting" }
local INDENT = "  "

--- A value's label, "name = ", padded so that the values of `labels` line up.
---@param labels string[]
---@param i integer
---@return string
function M.label(labels, i)
  local widest = 0
  for _, name in ipairs(labels) do
    widest = math.max(widest, #name)
  end
  return ("%s = %s"):format(labels[i], (" "):rep(widest - #labels[i]))
end

--- The lines and highlights that show `model` with its case `index` selected (any, without cases). `labels` are
--- the names of an input's lines, when the problem has them; `hint` is a last line that names the keys. `places`
--- are the lines that name a line of the solution, in order.
---@param model user.leetcode.panel.Model
---@param index integer
---@param labels string[]?
---@param hint string
---@return string[] lines
---@return user.leetcode.panel.Mark[] marks
---@return { row: integer, line: integer }[] places rows from 1
function M.result(model, index, labels, hint)
  local lines, marks, places = {}, {}, {}
  local function mark(col, end_col, group, over)
    marks[#marks + 1] = { row = #lines - 1, col = col, end_col = end_col, group = group, over = over }
  end
  local function heading(words, group)
    lines[#lines + 1] = words
    mark(0, -1, group or "LeetPanelHeading")
  end
  local function failure(error_lines, frames)
    for _, line in ipairs(error_lines or {}) do
      lines[#lines + 1] = INDENT .. line
      mark(#INDENT, -1, "LeetPanelProblem")
    end
    for _, frame in ipairs(frames or {}) do
      local place = frame.line and ("line %d  "):format(frame.line) or ""
      lines[#lines + 1] = INDENT .. place .. frame.text
      if frame.line then
        mark(#INDENT, #INDENT + #place, "LeetPanelLabel")
        places[#places + 1] = { row = #lines, line = frame.line }
      end
    end
  end
  -- The lines of one text, indented, as values; `diff_from` marks where each differs from the same line of it.
  local function values(texts, diff_from, diff_group)
    for i, line in ipairs(texts) do
      lines[#lines + 1] = INDENT .. line
      mark(#INDENT, -1, "LeetPanelValue")
      if diff_from then
        local span = diff_from[i] == nil and { 0, #line } or result.diff_span(line, diff_from[i])
        if span and span[2] > span[1] then mark(#INDENT + span[1], #INDENT + span[2], diff_group, true) end
      end
    end
  end
  local function block(case, input_heading)
    if case.status then
      local group = case.pass and "LeetPanelAccepted" or (case.pass == false and "LeetPanelFailed" or nil)
      heading(case.status, group)
      vim.list_extend(lines, case.notes or {})
      failure(case.error_lines, case.frames)
    end
    if case.input then
      heading(input_heading)
      for i, line in ipairs(case.input) do
        local label = (case.labelled and labels and labels[i]) and M.label(labels, i) or ""
        lines[#lines + 1] = INDENT .. label .. line
        if label ~= "" then mark(#INDENT, #INDENT + #label, "LeetPanelLabel") end
        mark(#INDENT + #label, -1, "LeetPanelValue")
      end
    end
    if case.stdout then
      -- (a local run keeps what is printed to stderr too)
      heading(model.kind == "local" and "Printed" or "Stdout")
      values(case.stdout)
    end
    -- (only on a case LeetCode failed: it accepts answers that differ from its own, as in another order)
    local differs = case.pass == false and case.output and case.expected
    if case.output then
      heading "Output"
      values(case.output, differs and case.expected or nil, "LeetPanelDiffOut")
    end
    if case.expected then
      heading(case.expected_source and ("Expected (%s)"):format(case.expected_source) or "Expected")
      values(case.expected, differs and case.output or nil, "LeetPanelDiffExp")
    end
  end

  local header = ("%s: "):format(KIND_WORDS[model.kind])
  lines[1] = header .. model.verdict
  mark(#header, #header + #model.verdict, VERDICT_GROUPS[model.class] or "LeetPanelFailed")
  local accepted_submission = model.kind == "submission" and model.class == "accepted"
  if model.passed and not accepted_submission then
    lines[1] = ("%s    %d / %d testcases passed"):format(lines[1], model.passed, model.total)
  elseif model.runtime and model.kind == "run" and model.class ~= "waiting" then
    lines[1] = ("%s    Runtime: %s"):format(lines[1], model.runtime)
  end
  for _, note in ipairs(model.notes) do
    lines[#lines + 1] = note
  end
  if accepted_submission then
    if model.passed then lines[#lines + 1] = ("%d / %d testcases passed"):format(model.passed, model.total) end
    for _, row in ipairs {
      { "Runtime", model.runtime, model.runtime_beats },
      { "Memory", model.memory, model.memory_beats },
    } do
      local name, amount, beats = unpack(row)
      if amount then
        local beaten = beats and ("   Beats %.2f%%"):format(beats) or ""
        lines[#lines + 1] = ("%-9s %s%s"):format(name, amount, beaten)
        mark(0, #name, "LeetPanelHeading")
      end
    end
  end
  failure(model.error_lines, model.frames)
  if model.stdout then
    heading "Stdout"
    values(model.stdout)
  end
  if model.cases[index] then block(model.cases[index], "Input") end
  if model.last then block(model.last, "Last executed input") end
  lines[#lines + 1] = ""
  lines[#lines + 1] = hint
  mark(0, -1, "LeetPanelHint")
  return lines, marks, places
end

--- The lines and highlights of the Test Result tab before there is a result: `words`, then `hint`.
---@param words string
---@param hint string
---@return string[] lines
---@return user.leetcode.panel.Mark[] marks
function M.no_result(words, hint)
  return { words, "", hint }, {
    { row = 0, col = 0, end_col = -1, group = "LeetPanelWaiting" },
    { row = 2, col = 0, end_col = -1, group = "LeetPanelHint" },
  }
end

---@class user.leetcode.panel.View what the winbar shows
---@field tab "testcase"|"result" the tab on screen
---@field count integer how many cases the strip has (0: no strip)
---@field selected integer the selected case
---@field marks table<integer, boolean>? by case, whether it passed; a case not there has no result
---@field source boolean the raw form of the cases is on screen
---@field width integer the window's width

local ELLIPSIS = " \226\128\166 "
local PASSED, FAILED = "\226\156\147 ", "\226\156\151 "

-- The first and last of the pills (of display widths `widths`) around `selected` that fit in `room` columns.
local function fitting(widths, selected, room)
  local first, last, used = selected, selected, widths[selected]
  local grew = true
  while grew do
    grew = false
    if last < #widths and used + widths[last + 1] <= room then
      last = last + 1
      used = used + widths[last]
      grew = true
    end
    if first > 1 and used + widths[first - 1] <= room then
      first = first - 1
      used = used + widths[first]
      grew = true
    end
  end
  return first, last
end

--- The winbar of a panel window: the two tabs, then the strip of cases with the selected one marked and, in the
--- Test Result tab, a mark per case that has a result. In a window too narrow for every case the strip shows the
--- cases around the selected one.
---@param view user.leetcode.panel.View
---@return string
function M.winbar(view)
  local on_testcase = view.tab == "testcase"
  local tabs = " Testcase  Test Result "
  local parts = {
    ("%%#%s# Testcase %%#%s# Test Result %%*"):format(
      on_testcase and "LeetPanelTabSel" or "LeetPanelTab",
      on_testcase and "LeetPanelTab" or "LeetPanelTabSel"
    ),
  }
  if on_testcase and view.source then
    parts[#parts + 1] = "   %#LeetPanelCaseSel# Source %*"
    return table.concat(parts)
  end
  if view.count == 0 then return parts[1] end

  local marks = view.marks or {}
  local pills, widths = {}, {}
  for i = 1, view.count do
    local passed = marks[i]
    local text = (" %sCase %d "):format(passed == nil and "" or (passed and PASSED or FAILED), i)
    local group = passed == nil and "LeetPanelCase" or (passed and "LeetPanelCaseOk" or "LeetPanelCaseErr")
    pills[i] = ("%%#%s%s#%s%%*"):format(group, i == view.selected and "Sel" or "", text)
    -- (and the space after it)
    widths[i] = vim.api.nvim_strwidth(text) + 1
  end
  local gap = "   "
  local room = view.width - vim.api.nvim_strwidth(tabs) - #gap - 2 * vim.api.nvim_strwidth(ELLIPSIS)
  local first, last = fitting(widths, view.selected, room)
  parts[#parts + 1] = gap
  if first > 1 then parts[#parts + 1] = ELLIPSIS end
  parts[#parts + 1] = table.concat(pills, " ", first, last)
  if last < view.count then parts[#parts + 1] = ELLIPSIS end
  return table.concat(parts)
end

return M
