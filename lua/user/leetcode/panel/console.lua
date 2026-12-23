-- One problem's testcase panel: a window under the solution with a Testcase tab (the cases, each a buffer of its
-- own, or their raw form in one buffer) and a Test Result tab; what its keys do; and what it does as the
-- problem's console for leetcode.nvim (lua/user/leetcode/plugin.lua, install_console): Run sends the cases as they
-- are in the panel, through the plugin's own runner, and the verdict is drawn here.
--
-- The cases are what the buffers on screen hold: there is no second copy. A run reads and checks them when it is
-- asked for, and keeps what it sent until the verdict, which is shown with that input. Nothing is stored: the
-- cases last until the problem closes.
local cases = require "user.leetcode.panel.cases"
local editor = require "user.leetcode.panel.editor"
local plugin = require "user.leetcode.plugin"
local render = require "user.leetcode.panel.render"
local result = require "user.leetcode.panel.result"
local untrusted = require "user.leetcode.untrusted"
local window = require "user.leetcode.panel.window"

local M = {}

--- The panel shows by itself, as a problem opens, under a solution window of at least this many lines.
M.AUTO_SHOW_MIN_HEIGHT = 24
-- The panel's first height: this share of the solution window's, and at least so many lines.
local SHARE, MIN_HEIGHT = 0.35, 8
-- How much of the reason of a failed request is shown (the texts of lua/user/leetcode/errors.lua are shorter).
local FAILURE_MAX_BYTES = 300

local function keys() return require "user.leetcode.keys" end

local function tell(text) vim.notify("LeetCode: " .. text, vim.log.levels.WARN) end

local function ask(prompt, on_yes)
  vim.ui.select({ "No", "Yes" }, { prompt = prompt }, function(answer)
    if answer == "Yes" then on_yes() end
  end)
end

-- A line that names keys: for each of `actions` ({ <names of keys>..., <word> }) what follows the prefix all
-- LeetCode keys share, then the word.
local function hint(actions)
  local parts = {}
  for _, action in ipairs(actions) do
    local suffixes = vim.tbl_map(keys().suffix, vim.list_slice(action, 1, #action - 1))
    parts[#parts + 1] = ("%s %s"):format(table.concat(suffixes, "/"), action[#action])
  end
  return ("%s +  %s"):format(keys().GROUP, table.concat(parts, "   "))
end

local TAB_KEYS = { { "panel_tab", "tab" }, { "console", "hide" } }
local function hints()
  return {
    case = hint {
      { "next_case", "prev_case", "case" },
      { "add_case", "add" },
      { "remove_case", "remove" },
      { "source", "source" },
      { "reset_cases", "reset" },
      unpack(TAB_KEYS),
    },
    source = hint { { "source", "cases" }, { "reset_cases", "reset" }, unpack(TAB_KEYS) },
    text = hint { { "reset_cases", "reset" }, unpack(TAB_KEYS) },
    result = hint { { "next_case", "prev_case", "case" }, { "use_input", "use the failing input" }, unpack(TAB_KEYS) },
    ["local"] = hint {
      { "next_case", "prev_case", "case" },
      { "local_run", "run again" },
      { "local_debug", "debug" },
      { "error_line", "error's line" },
      unpack(TAB_KEYS),
    },
  }
end

---@class user.leetcode.panel.Console
---@field problem user.leetcode.Problem
---@field shape user.leetcode.panel.Shape
---@field hints table<string, string>
---@field case_bufs integer[] the cases' buffers, while they are shown as tabs
---@field source_buf integer? the buffer of the cases' raw form, while they are shown so
---@field result_buf integer
---@field tab "testcase"|"result" the tab that is, or was last, on screen
---@field selected integer the case of the Testcase tab
---@field result_selected integer the case of the Test Result tab
---@field win integer? the panel's window, while it is shown
---@field height integer? the window's height when it was last hidden
---@field pending user.leetcode.panel.Sent? what was sent, until its verdict
---@field model user.leetcode.panel.Model? what the Test Result tab shows
---@field places { row: integer, line: integer }[] the rows of the Test Result tab that name a line of the solution
---@field local_run { stop: fun() }? the local run that is going (lua/user/leetcode/localrun/init.lua sets it)
---@field events user.leetcode.panel.Events
local Console = {}
Console.__index = Console

function Console:shown() return self.win ~= nil and vim.api.nvim_win_is_valid(self.win) end

-- The buffer of the tab on screen.
function Console:buffer()
  if self.tab == "result" then return self.result_buf end
  return self.source_buf or self.case_bufs[self.selected]
end

-- Puts the tab on screen into the window, with its winbar, when the panel is shown.
function Console:refresh()
  if not self:shown() then return end
  local buf = self:buffer()
  if vim.api.nvim_win_get_buf(self.win) ~= buf then window.show(self.win, buf) end
  local view = { tab = self.tab, source = self.source_buf ~= nil, width = vim.api.nvim_win_get_width(self.win) }
  if self.tab == "testcase" then
    view.count, view.selected = #self.case_bufs, self.selected
  else
    local blocks = self.model and self.model.cases or {}
    view.count, view.selected, view.marks = #blocks, self.result_selected, {}
    for i, block in ipairs(blocks) do
      view.marks[i] = block.pass
    end
  end
  window.set_winbar(self.win, render.winbar(view))
end

--- Shows the panel under the solution, with the focus when `focus`. Returns whether it is shown.
---@param focus boolean
---@return boolean
function Console:show(focus)
  if not self:shown() then
    local solution = self.problem.winid
    if not vim.api.nvim_win_is_valid(solution) then return false end
    local height = self.height or math.max(MIN_HEIGHT, math.floor(SHARE * vim.api.nvim_win_get_height(solution)))
    self.win = window.open(solution, self:buffer(), height)
    if not self.win then
      tell(("no room for the testcase panel: make the window taller, then press %s."):format(keys().lhs "console"))
      return false
    end
  end
  self:refresh()
  if focus then vim.api.nvim_set_current_win(self.win) end
  return true
end

--- Hides the panel; its cases, its result and its height stay.
function Console:hide()
  if not self:shown() then return end
  self.height = vim.api.nvim_win_get_height(self.win)
  local focused = vim.api.nvim_get_current_win() == self.win
  window.close(self.win)
  self.win = nil
  if focused and vim.api.nvim_win_is_valid(self.problem.winid) then vim.api.nvim_set_current_win(self.problem.winid) end
end

function Console:toggle()
  if self:shown() then return self:hide() end
  self:show(true)
end

-- Makes `list` the cases, as tabs or (`as_source`, and always for a problem whose cases are one text) in their
-- raw form, in new buffers: an edit before this cannot be undone into them.
function Console:fill(list, as_source)
  local old = vim.list_extend({ self.source_buf }, self.case_bufs)
  if as_source or not self.shape.lines then
    local look = { shape = self.shape, source = true, hint = self.shape.lines and self.hints.source or self.hints.text }
    self.source_buf, self.case_bufs = editor.new((cases.source(list)), look), {}
  else
    -- (a problem without examples starts with one case to fill in)
    if #list == 0 then list = { vim.split(("\n"):rep(self.shape.lines - 1), "\n") } end
    local look = { shape = self.shape, source = false, hint = self.hints.case }
    self.source_buf = nil
    self.case_bufs = vim.tbl_map(function(lines) return editor.new(lines, look) end, list)
  end
  self.selected = math.min(self.selected, math.max(#self.case_bufs, 1))
  self:refresh()
  for _, buf in ipairs(old) do
    editor.wipe(buf)
  end
end

-- The cases as the panel holds them now, or nil and why its raw form cannot be cut into cases.
function Console:read_cases()
  if self.source_buf then return cases.parse_source(editor.lines(self.source_buf), self.shape) end
  return vim.tbl_map(editor.lines, self.case_bufs)
end

function Console:draw_result()
  local lines, marks
  if self.model then
    local keys_hint = self.model.kind == "local" and self.hints["local"] or self.hints.result
    lines, marks, self.places = render.result(self.model, self.result_selected, self.shape.labels, keys_hint)
  else
    local run, submit = keys().lhs "run", keys().lhs "submit"
    lines, marks = render.no_result(("No result yet: run (%s) or submit (%s)."):format(run, submit), self.hints.result)
  end
  editor.set_result(self.result_buf, lines, marks)
end

-- Makes `model` what the Test Result tab shows, on its first failed case.
function Console:set_model(model)
  self.model, self.result_selected = model, model.first_failed or 1
  self:draw_result()
  self:refresh()
end

--- Shows the Test Result tab with `model`.
---@param model user.leetcode.panel.Model
function Console:show_result(model)
  self.tab = "result"
  self:set_model(model)
  self:show(false)
end

-- Puts the cursor of the panel's window on line `row` of the buffer it shows, or on its last line.
function Console:go_to_row(row)
  if not self:shown() then return end
  local last = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(self.win))
  vim.api.nvim_win_set_cursor(self.win, { math.min(row, last), 0 })
end

local SOURCE_IS_TEXT = "the cases are shown as source: add or remove their lines there, or show them as tabs with %s."
local ONE_TEXT = "this problem's testcases are one text, without cases."

-- Says why an action on single cases does nothing now, and returns true; false when the cases are tabs.
function Console:not_tabs()
  if not self.shape.lines then
    tell(ONE_TEXT)
  elseif self.source_buf then
    tell(SOURCE_IS_TEXT:format(keys().lhs "source"))
  end
  return self.source_buf ~= nil
end

--- The Testcase tab when the Test Result tab is on screen, and the other way round; shows the panel.
function Console:switch_tab()
  if self.tab == "testcase" then
    self.tab = "result"
  else
    self.tab = "testcase"
    -- (the case whose result was on screen)
    local case = self.model and self.model.cases[self.result_selected] and self:case_of_result()
    if case and self.case_bufs[case] then self.selected = case end
  end
  self:show(false)
end

--- The next case (`step` 1) or the one before (-1) of the tab on screen, round the ends; shows the panel.
---@param step integer
function Console:step_case(step)
  if self.tab == "result" then
    local count = self.model and #self.model.cases or 0
    if count == 0 then return tell "this result has no cases." end
    self.result_selected = (self.result_selected - 1 + step) % count + 1
    self:draw_result()
    self:show(false)
    return
  end
  if self:not_tabs() then return end
  local row = self:shown() and vim.api.nvim_win_get_cursor(self.win)[1] or 1
  self.selected = (self.selected - 1 + step) % #self.case_bufs + 1
  if self:show(false) then self:go_to_row(row) end
end

-- Adds the case `lines` after the last one and shows it in the Testcase tab.
function Console:append(lines)
  self.tab = "testcase"
  if self.source_buf then
    local first = vim.api.nvim_buf_line_count(self.source_buf) + 2
    editor.append(self.source_buf, vim.list_extend({ "" }, lines))
    if self:show(false) then self:go_to_row(first) end
    return
  end
  if #self.case_bufs >= cases.MAX_CASES then return tell(("at most %d testcases."):format(cases.MAX_CASES)) end
  self.case_bufs[#self.case_bufs + 1] =
    editor.new(lines, { shape = self.shape, source = false, hint = self.hints.case })
  self.selected = #self.case_bufs
  self:show(false)
end

--- Adds a copy of the case on screen as the last case.
function Console:copy_case()
  if self:not_tabs() then return end
  self:append(editor.lines(self.case_bufs[self.selected]))
end

--- Adds `lines`, an input LeetCode named, as the last case, and returns true; says why not when it is no case of
--- this problem.
---@param lines string[]
---@return boolean added
function Console:add_input(lines)
  if not cases.fits(lines, self.shape) then
    tell(("the input has %d lines and this problem takes %d: not added."):format(#lines, self.shape.lines))
    return false
  end
  self:append(lines)
  return true
end

--- Adds the input a submission failed at as the last case.
function Console:use_failing_input()
  local input = self.model and self.model.last_input
  if not input then return tell "there is no failing input to use: one comes with a submission that failed." end
  self:add_input(input)
end

--- Removes the case on screen, after a question.
function Console:remove_case()
  if self:not_tabs() then return end
  local buf = self.case_bufs[self.selected]
  if #self.case_bufs == 1 then return tell "a run needs at least one testcase." end
  ask(("Remove case %d?"):format(self.selected), function()
    -- (the cases as they are when the answer comes)
    local index = vim.iter(ipairs(self.case_bufs)):find(function(_, case_buf) return case_buf == buf end)
    if not index or #self.case_bufs == 1 then return end
    table.remove(self.case_bufs, index)
    self.selected = math.min(self.selected > index and self.selected - 1 or self.selected, #self.case_bufs)
    self:refresh()
    editor.wipe(buf)
  end)
end

--- Makes the cases LeetCode's examples again, after a question.
function Console:reset()
  ask("Reset the testcases to the examples?", function()
    self.tab, self.selected = "testcase", 1
    self:fill(vim.deepcopy(self.shape.examples), self.source_buf ~= nil)
  end)
end

--- Shows the cases in their raw form, one text with an empty line between cases, or as tabs again: the cursor
--- stays on its case. The raw form must be whole cases before it is left.
function Console:toggle_source()
  if not self.shape.lines then return tell(ONE_TEXT) end
  self.tab = "testcase"
  if not self.source_buf then
    local list = self:read_cases()
    local _, first_rows = cases.source(list)
    local row = first_rows[self.selected]
    self:fill(list, true)
    if self:show(false) then self:go_to_row(row) end
    return
  end
  local lines = editor.lines(self.source_buf)
  local list, problem = cases.parse_source(lines, self.shape)
  if list then
    local _
    _, problem = cases.validate(list, self.shape)
  end
  if problem then return tell(problem.text .. " Fix it before leaving the source.") end
  local row = self:shown() and vim.api.nvim_win_get_cursor(self.win)[1] or 1
  self.selected = cases.source_case_at(lines, row, self.shape)
  self:fill(list, false)
  self:show(false)
end

-- The number of the testcase whose result the Test Result tab shows, among the cases as they are now: they can have
-- been changed, added and removed since. Nil when it is none of them.
function Console:case_of_result()
  local number, list = self.result_selected, self:read_cases()
  local input = self.model.cases[number].input
  -- (what reads the cases next says what is wrong with them)
  if not input or not list then return number end
  local function is_it(i)
    return list[i] ~= nil and vim.deep_equal(vim.tbl_map(untrusted.show_invisible, list[i]), input)
  end
  return is_it(number) and number or vim.iter(ipairs(list)):find(is_it)
end

--- The number of the case on screen, in either tab; nil when a result is on screen whose case is gone.
---@return integer?
function Console:case_on_screen()
  if self.tab == "result" and self.model and self.model.cases[self.result_selected] then
    return self:case_of_result()
  end
  if not self.source_buf then return self.selected end
  local row = self:shown() and self.tab == "testcase" and vim.api.nvim_win_get_cursor(self.win)[1] or 1
  return cases.source_case_at(editor.lines(self.source_buf), row, self.shape)
end

--- Goes to the line of the solution that the result names under the cursor, else to the last one it names, which
--- is where the error was raised.
function Console:go_to_error()
  local place = self.places[#self.places]
  if not place then return tell "the result names no line of the solution." end
  if vim.api.nvim_get_current_win() == self.win and self.tab == "result" then
    local row = vim.api.nvim_win_get_cursor(self.win)[1]
    place = vim.iter(self.places):find(function(other) return other.row == row end) or place
  end
  local solution = self.problem.winid
  vim.api.nvim_set_current_win(solution)
  -- (the solution may have lost lines since)
  local last = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(solution))
  vim.cmd "normal! m'"
  vim.api.nvim_win_set_cursor(solution, { math.min(place.line, last), 0 })
  vim.cmd "normal! ^zv"
end

-- Shows what keeps the cases from being sent, where it is.
function Console:refuse(problem)
  self.tab = "testcase"
  local at_line = problem.case and problem.line and not self.source_buf
  if at_line then
    self.selected = problem.case
    if problem.json then editor.flag(self.case_bufs[problem.case], problem.line, "not a JSON value") end
  end
  if self:show(false) and at_line then self:go_to_row(problem.line) end
  tell(problem.text .. " Not run.")
end

--- The cases, when every one can be run; else nil, after showing what keeps them from it.
---@return string[][]?
function Console:checked_cases()
  local list, problem = self:read_cases()
  if list then
    local _
    _, problem = cases.validate(list, self.shape, true)
  end
  if problem then return self:refuse(problem) end
  return list
end

--- :Leet run and :Leet submit: checks the cases (for a run), then has leetcode.nvim send them, or the submission,
--- and shows the Test Result tab. Sends nothing when the cases cannot be sent, when a verdict is still awaited, when
--- a local run is going or when the solution lacks its code markers.
---@param submit boolean
function Console:run(submit)
  if plugin.runner_busy() then return tell "a run or submission is still waiting for LeetCode's verdict." end
  if self.local_run then return tell(("a local run is still going: %s stops it."):format(keys().lhs "local_run")) end
  ---@type user.leetcode.panel.Sent
  local sent = { kind = submit and "submission" or "run", cases = {}, shape = self.shape }
  if not submit then
    local list = self:checked_cases()
    if not list then return end
    sent.cases, sent.text = list, cases.serialise(list)
  end
  self.pending = sent
  local started = plugin.run(self.problem, submit, function()
    if self.pending ~= sent then return end
    self.pending = nil
    self:set_model(result.not_started(sent.kind))
  end)
  if not started then
    self.pending = nil
    return
  end
  self:show_result(result.waiting(sent.kind, "sending"))
end

--- What the console does for leetcode.nvim.
---@return user.leetcode.ConsoleHandlers
function Console:handlers()
  local function waiting(stage)
    if self.pending then self:set_model(result.waiting(self.pending.kind, stage)) end
  end
  return {
    run = function(submit) self:run(submit) end,
    toggle = function() self:toggle() end,
    close = function() self:close() end,
    sent_text = function()
      local text = self.pending and self.pending.text
      if not text then error("the testcase panel has no run to send", 0) end
      return text
    end,
    accepted = function() waiting "pending" end,
    progress = function(stage, failure)
      if stage then return waiting(stage) end
      local sent = self.pending
      if not sent then return end
      self.pending = nil
      self:set_model(result.failure(sent.kind, (untrusted.cut(failure, FAILURE_MAX_BYTES))))
    end,
    result = function(item)
      local sent = self.pending
      if not sent then return end
      self.pending = nil
      self:set_model(result.from_response(item, sent))
      for _, known in ipairs(result.expected_outputs(item, sent)) do
        self.events.expected_output(self.problem.slug, known.lines, known.output, sent.kind)
      end
    end,
  }
end

--- The problem closes: closes the window and wipes the buffers. Every step is tried; what failed is raised
--- together at the end.
function Console:close()
  self.pending = nil
  local failures = {}
  local function try(step, ...)
    local done, err = pcall(step, ...)
    if not done then failures[#failures + 1] = tostring(err) end
  end
  try(self.events.closing)
  local local_run = self.local_run
  self.local_run = nil
  if local_run then try(local_run.stop) end
  if self.win then try(window.close, self.win) end
  self.win = nil
  for _, buf in ipairs(vim.list_extend({ self.result_buf, self.source_buf }, self.case_bufs)) do
    try(editor.wipe, buf)
  end
  if #failures > 0 then error("the testcase panel did not close cleanly: " .. table.concat(failures, "; "), 0) end
end

---@class user.leetcode.panel.Events what a panel tells
---@field closing fun() the problem closes
---@field expected_output fun(slug: string, lines: string[], output: string, source: "run"|"submission") LeetCode named the output it expects for a case

--- A panel for `problem`, with LeetCode's examples as its cases, not shown yet.
---@param problem user.leetcode.Problem
---@param events user.leetcode.panel.Events
---@return user.leetcode.panel.Console
function M.new(problem, events)
  local self = setmetatable({
    problem = problem,
    shape = cases.shape(problem.examples, problem.meta),
    hints = hints(),
    case_bufs = {},
    result_buf = editor.new_result(),
    tab = "testcase",
    selected = 1,
    result_selected = 1,
    places = {},
    events = events,
  }, Console)
  self:fill(vim.deepcopy(self.shape.examples), false)
  self:draw_result()
  return self
end

return M
