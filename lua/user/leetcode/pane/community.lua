-- The Solutions view (<Leader>Lw): the solutions other people posted for the problem, most voted first and in
-- the solution's language unless s and a say otherwise, and under each its article. LeetCode is asked for a
-- page of the list when the view is first opened in a tab, on s, a, R and "Load more", and for a solution when
-- it is first opened.
local article = require "user.leetcode.pane.article"
local languages = require "user.leetcode.pane.languages"
local layout = require "user.leetcode.pane.layout"
local pages = require "user.leetcode.pages"
local pane = require "user.leetcode.pane"
local queries = require "user.leetcode.queries"
local stores = require "user.leetcode.pane.store"
local untrusted = require "user.leetcode.untrusted"

local M = {}

local ID = "solutions"
local ORDER_WORDS = { votes = "Most votes", recent = "Most recent" }

---@class user.leetcode.pane.SolutionsModel the list of one tab's problem
---@field slug string
---@field lang string the language it was asked in
---@field order "votes"|"recent"
---@field all boolean in every language
---@field state "loading"|"failed"|"ready"
---@field reason string?
---@field rows user.leetcode.SolutionRow[]
---@field has_next boolean?
---@field more boolean? the next page is being asked for
---@field note string? what the last "Load more" came to, when not to rows

local models = {} ---@type table<integer, user.leetcode.pane.SolutionsModel> by tab page
local bodies = stores.new() -- by the solution's id
local asked = {} ---@type table<string, boolean> the solutions being asked for, by id
local generation = 0 -- of the answers kept: one of before :Leet exit is dropped

local show_list, open_solution

local function model_of(problem)
  local model = models[problem.tabpage]
  return model and model.slug == problem.slug and model or nil
end

local function redraw(tabpage, model)
  local problem = pane.problem_in(tabpage)
  if problem and model_of(problem) == model then pane.refresh(tabpage, show_list(problem, model)) end
end

-- Whether more solutions follow the page `list`, the rows of which were added to `model`: LeetCode says how
-- many there are, and a page that is not full is the last.
local function follows(model, list, added)
  return added > 0 and #list.rows >= queries.SOLUTIONS_PAGE and #model.rows < (list.total or 0)
end

local function request(problem, model, on_list)
  local tabpage, mine = problem.tabpage, generation
  pane.ask(queries.solution_list, function(list, reason)
    if models[tabpage] ~= model or mine ~= generation then return end
    on_list(list, reason)
    redraw(tabpage, model)
  end, model.slug, #model.rows, model.order, not model.all and model.lang or nil)
end

-- Asks for the first page of `problem`'s solutions, in `order` and in the solution's language or `all`.
local function load(problem, order, all)
  ---@type user.leetcode.pane.SolutionsModel
  local model = { slug = problem.slug, lang = problem.lang, order = order, all = all, state = "loading", rows = {} }
  models[problem.tabpage] = model
  request(problem, model, function(list, reason)
    if not list then
      model.state, model.reason = "failed", reason
      return
    end
    model.state, model.rows = "ready", list.rows
    model.has_next = follows(model, list, #list.rows)
  end)
  return model
end

local function load_more(problem, model)
  if model.more then return end
  model.more, model.note = true, nil
  request(problem, model, function(list, reason)
    model.more = nil
    if not list then
      model.note = ("Could not load more: %s Enter tries again."):format(reason)
      return
    end
    local known = {}
    for _, row in ipairs(model.rows) do
      known[row.id] = true
    end
    local fresh = vim.tbl_filter(function(row) return not known[row.id] end, list.rows)
    vim.list_extend(model.rows, fresh)
    model.has_next = follows(model, list, #fresh)
    if #fresh == 0 then model.note = "LeetCode sent no new rows." end
  end)
  redraw(problem.tabpage, model)
end

-- LeetCode's `text` as a few plain letters in a line of Markdown.
local function plain(text, max_bytes)
  return (untrusted.one_line(untrusted.strip_controls(text or ""), max_bytes):gsub("[^%w %-_.]", ""))
end

---@param problem user.leetcode.OpenProblem
---@param row user.leetcode.SolutionRow
---@param solution user.leetcode.Solution?
---@param text string? what to say in place of a solution that is not there
---@return user.leetcode.pane.View
local function solution_view(problem, row, solution, text)
  local tabpage = problem.tabpage
  local function back()
    local now = pane.problem_in(tabpage)
    if now then pane.show(tabpage, show_list(now, model_of(now) or load(now, "votes", false)), true) end
  end
  local function reload() open_solution(problem, row, true) end
  local function website() pages.open_solution(row.id, row.slug) end
  local hint = "o website · R reload · Backspace list"
  if not solution then
    return {
      key = "solution:" .. row.id,
      id = ID,
      item = true,
      hint = hint,
      lines = { text },
      back = back,
      reload = reload,
      website = website,
    }
  end
  -- (the list's count when the solution's own answer has none)
  local votes = math.max(solution.votes or 0, row.votes)
  local about = { plain(solution.author or row.author, 40), ("▲ %d"):format(votes) }
  local date = solution.date or row.date
  if date and date:match "^[%d%-]+$" then about[#about + 1] = date end
  return (
    article.view {
      key = "solution:" .. row.id,
      id = ID,
      item = true,
      title = solution.title or row.title,
      about = table.concat(vim.tbl_filter(function(part) return part ~= "" end, about), " · "),
      text = solution.content,
      lang = problem.lang,
      hint = hint,
      back = back,
      reload = reload,
      website = website,
      redraw = function() pane.refresh(tabpage, solution_view(problem, row, solution)) end,
    }
  )
end

-- Shows the solution of `row`, asking LeetCode for it the first time, or again with `fresh`.
function open_solution(problem, row, fresh)
  local tabpage, id, mine = problem.tabpage, row.id, generation
  local body = not fresh and bodies:get(id)
  if body then return pane.show(tabpage, solution_view(problem, row, body), true) end
  pane.show(tabpage, solution_view(problem, row, nil, "Loading the solution..."), true)
  if asked[id] then return end
  asked[id] = true
  pane.ask(queries.solution, function(answer, reason)
    if mine ~= generation then return end
    asked[id] = nil
    local now = pane.problem_in(tabpage)
    if not now or now.slug ~= problem.slug then return end
    local text
    if not answer then
      text = ("Could not load the solution: %s R tries again."):format(reason)
    elseif answer.absent then
      text = "LeetCode sent no solution: it may have been deleted."
    else
      bodies:put(id, answer)
    end
    pane.refresh(tabpage, solution_view(now, row, not text and answer or nil, text))
  end, id)
end

-- The list's view.
---@param problem user.leetcode.OpenProblem
---@param model user.leetcode.pane.SolutionsModel
---@return user.leetcode.pane.View
function show_list(problem, model)
  local tabpage = problem.tabpage
  -- Page one again, in another order or of other languages when `order` or `all` say so.
  local function again(order, all)
    return function()
      if model.state == "loading" then return end
      local fresh = load(problem, order or model.order, all == nil and model.all or all)
      pane.refresh(tabpage, show_list(problem, fresh))
    end
  end
  local language = languages.find(model.lang)
  ---@type user.leetcode.pane.View
  local view = {
    key = ID,
    id = ID,
    title = ("Solutions · %s · %s"):format(
      ORDER_WORDS[model.order],
      model.all and "all languages" or (language and language.name or "this language") .. " only"
    ),
    hint = "Enter open · s order · a all languages / this one · R reload · o website · q description",
    lines = {},
    wrap_shift = layout.SOLUTION_TITLE_COLUMN,
    reload = again(),
    website = function() pages.open "solutions" end,
    keys = {
      s = { again(model.order == "votes" and "recent" or "votes"), desc = "Most votes / most recent" },
      a = { again(nil, not model.all), desc = "All languages / the solution's" },
    },
  }
  if model.state == "loading" then
    view.lines = { "Loading the solutions..." }
  elseif model.state == "failed" then
    view.lines = { ("Could not load the solutions: %s R tries again."):format(model.reason) }
  elseif #model.rows == 0 then
    view.lines = { "No solutions here. a shows those in every language." }
  else
    view.lines, view.marks = layout.solution_rows(model.rows)
    local more = model.more and "Loading more..." or model.note or (model.has_next and "Load more (Enter)" or nil)
    if more then vim.list_extend(view.lines, { "", more }) end
    view.keys["<CR>"] = {
      function()
        local at = pane.row(tabpage)
        if model.rows[at] then return open_solution(problem, model.rows[at]) end
        if at == #model.rows + 2 and model.has_next then load_more(problem, model) end
      end,
      desc = "Open the solution",
    }
  end
  return view
end

--- Shows the solutions of `problem`, asking LeetCode for them the first time in its tab.
---@param problem user.leetcode.OpenProblem
function M.open(problem)
  for tabpage in pairs(models) do
    if not vim.api.nvim_tabpage_is_valid(tabpage) then models[tabpage] = nil end
  end
  local model = model_of(problem) or load(problem, "votes", false)
  pane.show(problem.tabpage, show_list(problem, model), true)
end

--- Forgets the lists and the solutions.
function M.reset()
  models, asked = {}, {}
  bodies:clear()
  generation = generation + 1
end

return M
