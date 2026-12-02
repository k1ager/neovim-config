-- The Submissions view (<Leader>Lh): your submissions of the problem, newest first, and under each its page:
-- the verdict, what it failed at and its code, which p loads into the solution and d shows as a diff against
-- it. LeetCode is asked for a page of the list when the view is first opened in a tab and on "Load more", and
-- for a submission when it is first opened; signed out, nothing is asked.
local diff = require "user.leetcode.pane.diff"
local languages = require "user.leetcode.pane.languages"
local layout = require "user.leetcode.pane.layout"
local pages = require "user.leetcode.pages"
local pane = require "user.leetcode.pane"
local plugin = require "user.leetcode.plugin"
local queries = require "user.leetcode.queries"
local stores = require "user.leetcode.pane.store"

local M = {}

local ID = "submissions"
local SIGNED_OUT = "Sign in to LeetCode to see your submissions (the home page's Sign in)."
local EXPIRED = "LeetCode sent no submissions for this session: it may have expired. Sign in again (the home page)."

---@class user.leetcode.pane.SubmissionsModel the list of one tab's problem
---@field slug string
---@field state "loading"|"failed"|"absent"|"ready"
---@field reason string? why it failed
---@field rows user.leetcode.SubmissionRow[]
---@field last_key string?
---@field has_next boolean?
---@field more boolean? the next page is being asked for
---@field note string? what the last "Load more" came to, when not to rows
---@field at string? the id of the submission the cursor is put on

local models = {} ---@type table<integer, user.leetcode.pane.SubmissionsModel> by tab page
local details = stores.new() -- by id, once judged
local asked = {} ---@type table<string, boolean> the submissions being asked for, by id
local generation = 0 -- of the answers kept: one of before :Leet exit is dropped

local function keys() return require "user.leetcode.keys" end

local show_list, open_submission

-- The model of `problem`'s tab, when it is of that problem.
local function model_of(problem)
  local model = models[problem.tabpage]
  return model and model.slug == problem.slug and model or nil
end

-- Draws the list of `tabpage` again where it is shown.
local function redraw(tabpage, model)
  local problem = pane.problem_in(tabpage)
  if problem and model_of(problem) == model then pane.refresh(tabpage, show_list(problem, model)) end
end

-- Asks for the first page of `problem`'s submissions.
local function load(problem)
  local tabpage, mine = problem.tabpage, generation
  ---@type user.leetcode.pane.SubmissionsModel
  local model = { slug = problem.slug, state = "loading", rows = {} }
  models[tabpage] = model
  pane.ask(queries.submission_list, function(list, reason)
    if models[tabpage] ~= model or mine ~= generation then return end
    if not list then
      model.state, model.reason = "failed", reason
    elseif list.absent then
      model.state = "absent"
    else
      model.state, model.rows, model.last_key, model.has_next = "ready", list.rows, list.last_key, list.has_next
    end
    redraw(tabpage, model)
  end, problem.slug, 0, nil)
  return model
end

-- Asks for the page after the rows of `model`, and adds the submissions it does not have yet.
local function load_more(problem, model)
  if model.more then return end
  local tabpage, mine = problem.tabpage, generation
  model.more, model.note = true, nil
  pane.ask(queries.submission_list, function(list, reason)
    if models[tabpage] ~= model or mine ~= generation then return end
    model.more = nil
    if not list then
      model.note = ("Could not load more: %s Enter tries again."):format(reason)
    elseif list.absent then
      model.note, model.has_next = EXPIRED, false
    else
      local known = {}
      for _, row in ipairs(model.rows) do
        known[row.id] = true
      end
      local fresh = vim.tbl_filter(function(row) return not known[row.id] end, list.rows)
      vim.list_extend(model.rows, fresh)
      model.last_key, model.has_next = list.last_key, list.has_next and #fresh > 0
      if #fresh == 0 then model.note = "LeetCode sent no new rows." end
    end
    redraw(tabpage, model)
  end, problem.slug, #model.rows, model.last_key)
  redraw(tabpage, model)
end

-- Why the submission `detail` is not the code of `problem`'s solution in another state: it is of another
-- problem or in another language.
local function mismatch(problem, detail)
  if detail.slug ~= problem.slug then return "this submission is of another problem." end
  local theirs, ours = languages.find(detail.lang), languages.find(problem.lang)
  if detail.lang == problem.lang or (theirs and ours and theirs.slug == ours.slug) then return nil end
  return ("this submission is in %s and the solution in %s: switch with %s, then try again."):format(
    theirs and theirs.name or "another language",
    ours and ours.name or "another",
    keys().lhs "language"
  )
end

local function code_lines(detail)
  return vim.split((detail.code:gsub("\r\n?", "\n"):gsub("\n$", "")), "\n", { plain = true })
end

-- p: the submission's code becomes the solution's, after a question.
local function load_into_solution(problem, id, detail)
  local tabpage = problem.tabpage
  local code = code_lines(detail)
  local reason = mismatch(problem, detail) or select(2, plugin.solution_with(tabpage, code))
  if reason then return pane.tell(reason) end
  vim.ui.select({ "No", "Yes" }, { prompt = "Replace the solution's code with this submission's?" }, function(answer)
    if answer ~= "Yes" then return end
    -- (the solution as it is when the answer comes)
    local now = pane.problem_in(tabpage)
    local why = not now and "the problem has closed." or mismatch(now, detail)
    if why then return pane.tell(why) end
    local replaced, failure = plugin.replace_code(tabpage, code)
    if not replaced then return pane.tell(failure) end
    vim.api.nvim_set_current_win(now.winid)
    pane.tell(("loaded submission %s into the solution: u undoes it."):format(id), vim.log.levels.INFO)
  end)
end

---@param problem user.leetcode.OpenProblem
---@param row user.leetcode.SubmissionRow
---@param detail user.leetcode.Submission?
---@param text string? what to say in place of a submission that is not there
---@return user.leetcode.pane.View
local function submission_view(problem, row, detail, text)
  local tabpage = problem.tabpage
  ---@type user.leetcode.pane.View
  local view = {
    key = "submission:" .. row.id,
    id = ID,
    item = true,
    hint = "o website · R reload · Backspace list",
    lines = { text },
    back = function()
      local now = pane.problem_in(tabpage)
      if now then pane.show(tabpage, show_list(now, model_of(now) or load(now)), true) end
    end,
    reload = function() open_submission(problem, row, true) end,
    website = function() pages.open_submission(row.id) end,
  }
  if not detail then return view end
  local page = layout.submission(detail, row.status_text, require("user.leetcode.panel").labels(tabpage), os.time())
  local reopen = function() open_submission(problem, row) end
  view.hint = ("p into the solution · d diff · c copy code · %s%s"):format(
    page.input and keys().lhs "use_input" .. " input as a testcase · " or "",
    view.hint
  )
  view.lines, view.marks, view.markdown = page.lines, page.marks, true
  view.failing_input = page.input or false
  view.keys = {
    p = { function() load_into_solution(problem, row.id, detail) end, desc = "Load the code into the solution" },
    d = {
      function()
        local reason = mismatch(problem, detail)
        if reason then return pane.tell(reason) end
        diff.open(problem, row.id, code_lines(detail), reopen)
      end,
      desc = "Diff against the solution",
    },
    c = {
      function()
        vim.fn.setreg(vim.v.register, detail.code)
        pane.tell(("copied the submission's code (%d lines)."):format(#code_lines(detail)), vim.log.levels.INFO)
      end,
      desc = "Copy the code",
    },
  }
  return view
end

-- Shows the submission of `row`, asking LeetCode for it the first time, or again with `fresh`.
function open_submission(problem, row, fresh)
  local tabpage, id, mine = problem.tabpage, row.id, generation
  local detail = not fresh and details:get(id)
  if detail then return pane.show(tabpage, submission_view(problem, row, detail), true) end
  pane.show(tabpage, submission_view(problem, row, nil, "Loading the submission..."), true)
  if asked[id] then return end
  asked[id] = true
  pane.ask(queries.submission, function(answer, reason)
    if mine ~= generation then return end
    asked[id] = nil
    local now = pane.problem_in(tabpage)
    if not now or now.slug ~= problem.slug then return end
    local text
    if not answer then
      text = ("Could not load the submission: %s R tries again."):format(reason)
    elseif answer.absent then
      text = "LeetCode sent no details: the session may have expired."
    elseif answer.status then
      -- (one that LeetCode still judges is asked for again)
      details:put(id, answer)
    end
    pane.refresh(tabpage, submission_view(now, row, not text and answer or nil, text))
  end, id)
end

-- The list's view.
---@param problem user.leetcode.OpenProblem
---@param model user.leetcode.pane.SubmissionsModel?
---@return user.leetcode.pane.View
function show_list(problem, model)
  local tabpage = problem.tabpage
  local function reload()
    if model and model.state == "loading" then return end
    local row = model and model.rows[pane.row(tabpage) or 0]
    M.open(problem, true)
    local fresh = model_of(problem)
    if fresh and row then fresh.at = row.id end
  end
  ---@type user.leetcode.pane.View
  local view = {
    key = ID,
    id = ID,
    title = "Submissions",
    hint = "Enter open · R reload · o website · q description",
    lines = {},
    reload = reload,
    website = function() pages.open "submissions" end,
  }
  if not model then
    view.lines = { SIGNED_OUT }
  elseif model.state == "loading" then
    view.lines = { "Loading your submissions..." }
  elseif model.state == "failed" then
    view.lines = { ("Could not load your submissions: %s R tries again."):format(model.reason) }
  elseif model.state == "absent" then
    view.lines = { EXPIRED }
  elseif #model.rows == 0 then
    view.lines = { "No submissions of this problem yet." }
  else
    view.lines, view.marks = layout.submission_rows(model.rows, os.time())
    local more = model.more and "Loading more..." or model.note or (model.has_next and "Load more (Enter)" or nil)
    if more then vim.list_extend(view.lines, { "", more }) end
    for index, row in ipairs(model.rows) do
      if row.id == model.at then view.row = index end
    end
    model.at = nil
    view.keys = {
      ["<CR>"] = {
        function()
          local at = pane.row(tabpage)
          if model.rows[at] then return open_submission(problem, model.rows[at]) end
          if at == #model.rows + 2 and model.has_next then load_more(problem, model) end
        end,
        desc = "Open the submission",
      },
    }
  end
  return view
end

--- Shows the submissions of `problem`, asking LeetCode for them the first time in its tab, or again with
--- `fresh`. Signed out, it says so and asks nothing.
---@param problem user.leetcode.OpenProblem
---@param fresh boolean?
function M.open(problem, fresh)
  for tabpage in pairs(models) do
    if not vim.api.nvim_tabpage_is_valid(tabpage) then models[tabpage] = nil end
  end
  local model
  if plugin.signed_in() then
    model = not fresh and model_of(problem) or load(problem)
  else
    models[problem.tabpage] = nil
  end
  pane.show(problem.tabpage, show_list(problem, model), true)
end

--- Forgets the lists and the submissions.
function M.reset()
  models, asked = {}, {}
  details:clear()
  generation = generation + 1
end

return M
