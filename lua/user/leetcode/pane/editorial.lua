-- The Editorial view (<Leader>Le): LeetCode's own article on the problem, asked for when the view is first
-- opened and kept until :Leet exit. An editorial's code is not in its text: the article names code blocks that
-- LeetCode keeps apart, which one more request loads, all of them at once.
local article = require "user.leetcode.pane.article"
local markdown = require "user.leetcode.pane.markdown"
local pages = require "user.leetcode.pages"
local pane = require "user.leetcode.pane"
local queries = require "user.leetcode.queries"
local stores = require "user.leetcode.pane.store"

local M = {}

local KEY = "editorial"
local HINT = "o website · R reload · q description"

---@class user.leetcode.pane.EditorialEntry
---@field state "loading"|"failed"|"ready"
---@field reason string? why it failed
---@field editorial user.leetcode.Editorial?
---@field codes table<string, user.leetcode.CodeOfLanguage[]|false>?
---@field codes_reason string? why its code blocks are not there

local entries = stores.new() -- by the problem's slug

local load

---@param problem user.leetcode.OpenProblem
---@param entry user.leetcode.pane.EditorialEntry
---@return user.leetcode.pane.View
local function view_of(problem, entry)
  local function reload()
    if entry.state == "loading" then return end
    pane.refresh(problem.tabpage, view_of(problem, load(problem)))
  end
  local function website() pages.open "editorial" end
  local function notice(text)
    return { key = KEY, id = KEY, hint = HINT, lines = { text }, reload = reload, website = website }
  end
  local editorial = entry.editorial
  if entry.state == "loading" then return notice "Loading the editorial..." end
  if entry.state == "failed" then
    return notice(("Could not load the editorial: %s R tries again."):format(entry.reason))
  end
  if editorial.absent then return notice "This problem has no editorial." end
  if editorial.locked then
    return notice "The editorial of this problem is for LeetCode Premium, which this account does not have. o opens it on the website."
  end
  return (
    article.view {
      key = KEY,
      id = KEY,
      title = editorial.title or problem.title,
      text = editorial.content,
      lang = problem.lang,
      codes = entry.codes,
      codes_reason = entry.codes_reason,
      hint = HINT,
      reload = reload,
      website = website,
      redraw = function() pane.refresh(problem.tabpage, view_of(problem, entry)) end,
    }
  )
end

-- Asks LeetCode for the editorial of `problem`, and for its code blocks when it has some; the view is drawn
-- again when it is there.
---@param problem user.leetcode.OpenProblem
---@return user.leetcode.pane.EditorialEntry
function load(problem)
  local slug, tabpage = problem.slug, problem.tabpage
  ---@type user.leetcode.pane.EditorialEntry
  local entry = { state = "loading" }
  entries:put(slug, entry)
  -- (an answer to a request that was made again since, or before :Leet exit, is dropped)
  local function is_current() return entries:get(slug) == entry end
  local function finish(state, reason)
    entry.state, entry.reason = state, reason
    local now = pane.problem_in(tabpage)
    if now and now.slug == slug then pane.refresh(tabpage, view_of(now, entry)) end
  end
  pane.ask(queries.editorial, function(editorial, reason)
    if not is_current() then return end
    if not editorial then return finish("failed", reason) end
    entry.editorial = editorial
    local ids = editorial.content and markdown.render(editorial.content).playground_ids or {}
    if #ids == 0 then return finish "ready" end
    pane.ask(queries.playground, function(codes, why)
      if not is_current() then return end
      entry.codes, entry.codes_reason = codes, why
      finish "ready"
    end, ids)
  end, slug)
  return entry
end

--- Shows the editorial of `problem`, asking LeetCode for it the first time.
---@param problem user.leetcode.OpenProblem
function M.open(problem)
  local entry = entries:get(problem.slug) or load(problem)
  pane.show(problem.tabpage, view_of(problem, entry), true)
end

--- Forgets the editorials.
function M.reset() entries:clear() end

return M
