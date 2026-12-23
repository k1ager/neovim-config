-- The testcase panel: under each problem's solution, a window with a Testcase tab and a Test Result tab, as on
-- the website (console.lua has one problem's). It takes the place of leetcode.nvim's floating console, so the
-- plugin's :Leet run, submit and console reach it; its other actions are <Leader>L keys
-- (lua/user/leetcode/keys.lua), which work from any window of the problem's tab. Nothing in the panel maps a key
-- of its own. This file is required by buffers.lua for FILETYPE alone: it requires its parts inside functions.
local M = {}

--- The filetype of the panel's buffers.
M.FILETYPE = "leetcode_panel"

local open = {} ---@type user.leetcode.panel.Console[] the panels of the open problems
local augroup -- from on_enter to on_leave
local observer ---@type (fun(slug: string, lines: string[], output: string, source: string))?

--- Has `observe` called with every output LeetCode names as the one it expects for a case (nil: no more).
---@param observe fun(slug: string, lines: string[], output: string, source: "run"|"submission")?
function M.on_expected_output(observe) observer = observe end

--- The panel of the problem in `tabpage`.
---@param tabpage integer
---@return user.leetcode.panel.Console?
function M.of(tabpage)
  return vim.iter(open):find(function(console)
    local win = console.problem.winid
    return vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) == tabpage
  end)
end

--- leetcode.nvim's `enter` hook: the panel's colours, now and after every colourscheme.
function M.on_enter()
  local render = require "user.leetcode.panel.render"
  augroup = vim.api.nvim_create_augroup("user_leetcode_panel", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", { group = augroup, callback = render.define_highlights })
  -- (the strip of cases in the winbar is cut to the window's width)
  vim.api.nvim_create_autocmd("WinResized", {
    group = augroup,
    callback = function()
      for _, console in ipairs(open) do
        console:refresh()
      end
    end,
  })
  render.define_highlights()
end

--- leetcode.nvim's `leave` hook. The panels themselves go with their problems, which the plugin closes on a later
--- turn of the loop (lua/leetcode-ui/question.lua, _unmount).
function M.on_leave()
  if augroup then vim.api.nvim_del_augroup_by_id(augroup) end
  augroup = nil
end

--- leetcode.nvim's `question_enter` hook, with the problem `q` as the plugin gives it: the problem gets its panel,
--- shown once the plugin has finished opening the problem when the solution's window is tall enough. A language of
--- an open problem keeps the panel it has.
---@param q table
function M.on_problem_open(q)
  local Console = require "user.leetcode.panel.console"
  require("user.leetcode.plugin").install_console(q, function(problem)
    local console
    console = Console.new(problem, {
      closing = function()
        open = vim.tbl_filter(function(other) return other ~= console end, open)
      end,
      expected_output = function(...)
        if observer then observer(...) end
      end,
    })
    open[#open + 1] = console
    vim.schedule(function()
      local solution = problem.winid
      local shows = vim.tbl_contains(open, console)
        and vim.api.nvim_win_is_valid(solution)
        and vim.api.nvim_win_get_height(solution) >= Console.AUTO_SHOW_MIN_HEIGHT
      if shows then console:show(false) end
    end)
    return console:handlers()
  end)
end

-- What the panel's keys do, each a method of a problem's panel.
local ACTIONS = {
  switch_tab = function(console) console:switch_tab() end,
  next_case = function(console) console:step_case(1) end,
  prev_case = function(console) console:step_case(-1) end,
  copy_case = function(console) console:copy_case() end,
  remove_case = function(console) console:remove_case() end,
  toggle_source = function(console) console:toggle_source() end,
  reset = function(console) console:reset() end,
  use_failing_input = function(console) console:use_failing_input() end,
  go_to_error = function(console) console:go_to_error() end,
  run_here = function(console) require("user.leetcode.localrun").run(console) end,
  debug_case = function(console) require("user.leetcode.localrun.debug").start(console) end,
}

--- Does `action` (a name of ACTIONS) in the panel of the current tab's problem.
---@param action string
function M.act(action)
  local run = ACTIONS[action]
  if not run then error(("the testcase panel has no action named %q"):format(action), 2) end
  local console = M.of(vim.api.nvim_get_current_tabpage())
  if not console then return vim.notify("LeetCode: no problem is open in this tab.", vim.log.levels.WARN) end
  run(console)
end

--- Adds `lines`, an input LeetCode named, as the last testcase of the current tab's problem, and shows it.
---@param lines string[]
function M.add_input(lines)
  local console = M.of(vim.api.nvim_get_current_tabpage())
  if not console then return vim.notify("LeetCode: no problem is open in this tab.", vim.log.levels.WARN) end
  console:add_input(lines)
end

--- What the values of a testcase of the problem in `tabpage` are called, when the problem names them all.
---@param tabpage integer
---@return string[]?
function M.labels(tabpage)
  local console = M.of(tabpage)
  return console and console.shape.labels or nil
end

--- The panel's window in `tabpage`, while it is shown: for tests.
---@param tabpage integer
---@return integer?
function M.window(tabpage)
  local console = M.of(tabpage)
  return console and console:shown() and console.win or nil
end

return M
