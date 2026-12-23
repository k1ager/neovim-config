-- From an open problem, as its panel has it, to the job of a local run or a debug session: its code, its cases and
-- the outputs LeetCode expects for them; or why this problem cannot be run on this machine.
local expected = require "user.leetcode.localrun.expected"
local plugin = require "user.leetcode.plugin"
local request = require "user.leetcode.localrun.request"

local M = {}

local OTHER_LANGUAGE = "local runs are for Python 3; this solution is in another language."

--- Says `words` about local runs to the user.
---@param words string
function M.tell(words) vim.notify("Local run: " .. words, vim.log.levels.WARN) end

--- The driver's path.
---@return string
function M.driver()
  local path = vim.api.nvim_get_runtime_file(request.DRIVER, false)[1]
  if not path then error(("%s is not on 'runtimepath'"):format(request.DRIVER), 0) end
  return path
end

--- The Python that runs solutions, or nil when there is none.
---@return string?
function M.python()
  local path = vim.fn.exepath "python3"
  return path ~= "" and path or nil
end

-- The open problem of `console`, when its solution is in the language of local runs.
local function python_problem(console)
  local open = vim
    .iter(plugin.open_problems())
    :find(function(problem) return problem.winid == console.problem.winid end)
  return open and open.lang == request.LANGUAGE and open or nil
end

--- How many cases the panel of the solution `buf` offers for a debug session: none when the buffer is no open
--- Python 3 solution, or its cases cannot be read now.
---@param buf integer
---@return user.leetcode.panel.Console?
---@return integer count
function M.offered(buf)
  local open = vim.iter(plugin.open_problems()):find(function(problem) return problem.bufnr == buf end)
  if not open or open.lang ~= request.LANGUAGE then return nil, 0 end
  local console = require("user.leetcode.panel").of(open.tabpage)
  if not console or not request.spec_of(console.problem.meta) then return nil, 0 end
  return console, #(console:read_cases() or {})
end

---@class user.leetcode.localrun.Collected
---@field job user.leetcode.localrun.Job
---@field many_answers boolean

--- Writes the solution of `console`'s problem to its file, and collects what a run of all its cases, or a debug
--- session of the case `only`, needs. Returns nil after saying why it cannot be run.
---@param console user.leetcode.panel.Console
---@param only integer?
---@return user.leetcode.localrun.Collected?
function M.collect(console, only)
  local open = python_problem(console)
  if not open then return M.tell(OTHER_LANGUAGE) end
  local problem = console.problem
  local spec, refusal = request.spec_of(problem.meta)
  if spec and console.shape.lines ~= request.case_lines(spec) then
    spec, refusal = nil, request.UNKNOWN_SHAPE
  end
  if not spec then return M.tell(refusal) end
  local section = plugin.code_section(open.tabpage)
  if not section then return M.tell(plugin.NO_CODE_SECTION) end
  local list = console:checked_cases()
  if not list then return nil end
  if only and not list[only] then return M.tell(("there is no case %d any more."):format(only)) end
  local written, err = pcall(require("user.leetcode.solutions").write, open.bufnr)
  if not written then return M.tell(("the solution cannot be saved: %s"):format(err)) end

  local html = plugin.description_html(problem)
  local examples = expected.examples(html)
  local any_order, many_answers = expected.flags(html)
  local names = spec.params and vim.tbl_map(function(param) return param.name end, spec.params) or nil
  local cases = {}
  for i, lines in ipairs(list) do
    if not only or i == only then
      local output, source = expected.find(problem.slug, examples, names, lines)
      cases[#cases + 1] = { index = i, lines = lines, expected = output, expected_source = source }
    end
  end
  return {
    many_answers = many_answers,
    job = {
      mode = only and "debug" or "run",
      solution = vim.api.nvim_buf_get_name(open.bufnr),
      first_line = #section.before + 1,
      code = section.code,
      prelude = require("user.leetcode.python").prelude_path(),
      spec = spec,
      cases = cases,
      any_order = any_order,
    },
  }
end

return M
