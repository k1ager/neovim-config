-- The current tab's problem on the website, opened in the default browser (vim.ui.open): its own page, or another
-- page of it. The addresses are built from the plugin's own link of the problem, so nothing is asked of LeetCode
-- and no sign-in is needed (:Leet open needs one, which is just when an expired session sends you to the website).
-- The forms of the pages other than the problem's are LeetCode's at the time of writing, unchecked. The link comes
-- from LeetCode's answers, so only a link of the form https://leetcode.<domain>/problems/<slug>/ reaches the
-- browser: anything else opens nothing. The same holds for a submission's and a solution's page, built from an
-- id of digits, and for a link of an article (open_link), which opens when it is an http or https address.
local plugin = require "user.leetcode.plugin"
local untrusted = require "user.leetcode.untrusted"

local M = {}

-- The pages, in the order they are offered, each by the path after the problem's link.
local PAGES = {
  { name = "problem", label = "Problem", path = "" },
  { name = "editorial", label = "Editorial", path = "editorial/" },
  { name = "solutions", label = "Solutions", path = "solutions/" },
  { name = "submissions", label = "Submissions", path = "submissions/" },
}

local function page_named(name)
  local page = vim.iter(PAGES):find(function(candidate) return candidate.name == name end)
  if not page then error(("user.leetcode.pages has no page named %q"):format(name), 3) end
  return page
end

-- The form of a problem's link on the LeetCode site leetcode.nvim is set up for.
local function problem_link_pattern() return "^https://leetcode%." .. vim.pesc(plugin.domain()) .. "/problems/[%w%-]+/$" end

--- The address of the page `name` ("problem", "editorial", "solutions" or "submissions") of the problem whose page
--- is `link`, or nil when `link` is not of the form https://leetcode.<domain>/problems/<slug>/, the domain the one
--- leetcode.nvim is set up for (plugin.domain) and the slug letters, digits and "-". Raises for an unknown page.
---@param link string
---@param name string
---@return string?
function M.url(link, name)
  local page = page_named(name)
  if not link:match(problem_link_pattern()) then return nil end
  return link .. page.path
end

-- The problem open in the current tab, or nil after saying there is none.
local function current_problem()
  local tabpage = vim.api.nvim_get_current_tabpage()
  local problem = vim.iter(plugin.open_problems()):find(function(open) return open.tabpage == tabpage end)
  if not problem then vim.notify("LeetCode: no problem is open in this tab.", vim.log.levels.WARN) end
  return problem
end

-- Opens `url`, an address of a form checked here, in the browser.
local function browse(url)
  local _, err = vim.ui.open(url)
  if err then vim.notify(("LeetCode: could not open %s: %s"):format(url, err), vim.log.levels.ERROR) end
end

-- (the link is not quoted: it is made of LeetCode's answer)
local function refuse_link()
  vim.notify(
    ("LeetCode: the problem's link is not of the form https://leetcode.%s/problems/<name>/, so no page is opened."):format(
      plugin.domain()
    ),
    vim.log.levels.WARN
  )
end

local function open_page(problem, name)
  local url = M.url(problem.link, name)
  if not url then return refuse_link() end
  browse(url)
end

--- The address of the page of the submission `id` on the site leetcode.nvim is set up for, or nil for an id
--- that is not digits.
---@param id string
---@return string?
function M.submission_url(id)
  if not id:match "^%d+$" then return nil end
  return ("https://leetcode.%s/submissions/detail/%s/"):format(plugin.domain(), id)
end

--- The address of the page of the community solution `id`, named `slug` there, of the problem whose page is
--- `link`; nil when the link has not the form `url` takes, the id is not digits, or the name is not letters,
--- digits and "-".
---@param link string
---@param id string
---@param slug string?
---@return string?
function M.solution_url(link, id, slug)
  local solutions = M.url(link, "solutions")
  if not solutions or not id:match "^%d+$" or not (slug and slug:match "^[%w%-]+$") then return nil end
  return ("%s%s/%s/"):format(solutions, id, slug)
end

--- Opens the page of the submission `id` in the browser.
---@param id string
function M.open_submission(id)
  local url = M.submission_url(id)
  if url then browse(url) end
end

--- Opens the page of the community solution `id`, named `slug`, of the current tab's problem in the browser;
--- the problem's Solutions page when LeetCode named the solution in a form that makes no address.
---@param id string
---@param slug string?
function M.open_solution(id, slug)
  local problem = current_problem()
  if not problem then return end
  local url = M.solution_url(problem.link, id, slug) or M.url(problem.link, "solutions")
  if not url then return refuse_link() end
  browse(url)
end

--- Opens `url`, a link of one of LeetCode's articles, in the browser when it is an http or https address
--- (untrusted.is_web_url); says so when it is none. The address is LeetCode's text: no message holds it.
---@param url string
function M.open_link(url)
  if not untrusted.is_web_url(url) then
    return vim.notify("LeetCode: only http and https links are opened.", vim.log.levels.WARN)
  end
  local _, err = vim.ui.open(url)
  if err then vim.notify("LeetCode: could not open the link in the browser.", vim.log.levels.ERROR) end
end

--- Opens the page `name` (see `url`) of the current tab's problem in the browser.
---@param name string
function M.open(name)
  page_named(name)
  local problem = current_problem()
  if problem then open_page(problem, name) end
end

--- Asks which page of the current tab's problem to open in the browser, and opens it.
function M.pick()
  local problem = current_problem()
  if not problem then return end
  vim.ui.select(PAGES, {
    prompt = "Open in the browser",
    format_item = function(page) return page.label end,
  }, function(page)
    if page then open_page(problem, page.name) end
  end)
end

return M
