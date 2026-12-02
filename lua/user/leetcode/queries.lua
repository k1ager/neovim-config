-- LeetCode's GraphQL for the views of a problem (lua/user/leetcode/pane/): the one place that knows the queries.
-- Per operation a `request` that gives the query's text and its variables, and a `read` that makes a model of
-- the answer's `data`. Values go only into the variables, never into a query's text. Every field of an answer is
-- untrusted: a reader checks each one it uses, cuts each text to a size, ignores the others, and never raises.
-- For an answer it cannot use it returns nil and the path of the first bad field, in this file's own words and
-- never a value of the answer's. A JSON null is vim.NIL here (leetcode.nvim decodes without `luanil`), and
-- counts as absent. The queries were checked against leetcode.com's schema only. Pure Lua: it loads in a Neovim
-- without the configuration (tests/leetcode_queries.lua).
local untrusted = require "user.leetcode.untrusted"

local M = {}

--- How many rows one request for a list asks for.
M.SUBMISSIONS_PAGE = 20
M.SOLUTIONS_PAGE = 15
--- How many code blocks of an editorial one request asks for.
M.PLAYGROUND_MAX = 12
--- The orders of community solutions, by this configuration's name for them.
M.ORDERS = { votes = "MOST_VOTES", recent = "MOST_RECENT" }

-- How much of a text is kept: names and titles; a submission's outputs; code and articles.
local NAME_MAX, OUTPUT_MAX, TEXT_MAX = 300, 64 * 1024, 512 * 1024
-- How many items of a list are read.
local LIST_MAX = 50
-- The most digits of an id: a number of that many is exact in a double.
local ID_MAX_DIGITS = 15

local function absent(value) return value == nil or value == vim.NIL end

local function text(value, max)
  if type(value) ~= "string" then return nil end
  return (untrusted.cut(value, max))
end

local function number(value) return type(value) == "number" and value == value and value or nil end

-- An id as its digits: from a whole number, or from a text of digits.
local function digits(value)
  if type(value) == "number" and value % 1 == 0 and value >= 0 then value = ("%d"):format(value) end
  if type(value) == "string" and #value <= ID_MAX_DIGITS and value:match "^%d+$" then return value end
  return nil
end

local function list(value)
  if type(value) ~= "table" or not vim.islist(value) then return nil end
  return vim.list_slice(value, 1, LIST_MAX)
end

-- A reader that never raises: whatever `read` trips over in an answer is "an unexpected shape".
local function careful(read)
  return function(...)
    local ran, model, path = pcall(read, ...)
    if not ran then return nil, "data" end
    return model, path
  end
end

------------------------------------------------------------------------------------------------ submissions

---@class user.leetcode.SubmissionRow
---@field id string digits
---@field status integer? LeetCode's status code (10: accepted)
---@field status_text string
---@field lang string? the language's slug or name, as LeetCode names it
---@field lang_name string?
---@field runtime string?
---@field memory string?
---@field timestamp integer seconds
---@field pending boolean

---@class user.leetcode.SubmissionList
---@field absent boolean? LeetCode sent no list: signed out, or the session has expired
---@field rows user.leetcode.SubmissionRow[]
---@field last_key string? what the next page is asked with
---@field has_next boolean

M.submission_list = {}

---@param slug string
---@param offset integer how many rows are loaded already
---@param last_key string? the last answer's
function M.submission_list.request(slug, offset, last_key)
  return [[
query submissionList($questionSlug: String!, $offset: Int!, $limit: Int!, $lastKey: String) {
  questionSubmissionList(questionSlug: $questionSlug, offset: $offset, limit: $limit, lastKey: $lastKey) {
    lastKey
    hasNext
    submissions { id status statusDisplay lang langName runtime memory timestamp isPending }
  }
}]],
    { questionSlug = slug, offset = offset, limit = M.SUBMISSIONS_PAGE, lastKey = last_key }
end

---@return user.leetcode.SubmissionList? model
---@return string? bad_field
M.submission_list.read = careful(function(data)
  local answer = data.questionSubmissionList
  if absent(answer) or absent(answer.submissions) then return { absent = true, rows = {}, has_next = false } end
  if type(answer) ~= "table" then return nil, "questionSubmissionList" end
  local items = list(answer.submissions)
  if not items then return nil, "questionSubmissionList.submissions" end
  local rows = {}
  for i, item in ipairs(items) do
    local path = ("questionSubmissionList.submissions[%d]"):format(i)
    if type(item) ~= "table" then return nil, path end
    local row = {
      id = digits(item.id),
      status = number(item.status),
      status_text = text(item.statusDisplay, NAME_MAX),
      lang = text(item.lang, NAME_MAX),
      lang_name = text(item.langName, NAME_MAX),
      runtime = text(item.runtime, NAME_MAX),
      memory = text(item.memory, NAME_MAX),
      timestamp = tonumber(digits(item.timestamp)),
      pending = item.isPending == true or item.isPending == "Pending",
    }
    if not row.id then return nil, path .. ".id" end
    if not row.status_text then return nil, path .. ".statusDisplay" end
    if not row.timestamp then return nil, path .. ".timestamp" end
    rows[i] = row
  end
  return { rows = rows, last_key = text(answer.lastKey, NAME_MAX), has_next = answer.hasNext == true }
end)

---@class user.leetcode.Submission
---@field absent boolean? LeetCode sent no details
---@field code string
---@field slug string the problem's
---@field lang string? the language's slug
---@field lang_name string?
---@field status integer? nil while LeetCode judges
---@field runtime string?
---@field memory string?
---@field runtime_beats number? a percentage
---@field memory_beats number?
---@field timestamp integer?
---@field runtime_error string?
---@field compile_error string?
---@field last_input string? the input it ended at, one value per line
---@field output string?
---@field expected string?
---@field stdout string?
---@field passed integer?
---@field total integer?

M.submission = {}

---@param id string digits (a row's id)
function M.submission.request(id)
  assert(digits(id), "a submission's id is digits")
  return [[
query submissionDetails($submissionId: Int!) {
  submissionDetails(submissionId: $submissionId) {
    runtimeDisplay
    runtimePercentile
    memoryDisplay
    memoryPercentile
    code
    timestamp
    statusCode
    lang { name verboseName }
    question { titleSlug }
    runtimeError
    compileError
    lastTestcase
    codeOutput
    expectedOutput
    stdOutput
    totalCorrect
    totalTestcases
  }
}]],
    { submissionId = tonumber(id) }
end

-- A text of a submission that says something: LeetCode sends "" for what did not happen.
local function said(value)
  local kept = text(value, OUTPUT_MAX)
  return kept ~= "" and kept or nil
end

---@return user.leetcode.Submission? model
---@return string? bad_field
M.submission.read = careful(function(data)
  local answer = data.submissionDetails
  if absent(answer) then return { absent = true } end
  if type(answer) ~= "table" then return nil, "submissionDetails" end
  local code = text(answer.code, TEXT_MAX)
  if not code then return nil, "submissionDetails.code" end
  local slug = type(answer.question) == "table" and text(answer.question.titleSlug, NAME_MAX)
  if not slug then return nil, "submissionDetails.question.titleSlug" end
  local lang = type(answer.lang) == "table" and answer.lang or {}
  return {
    code = code,
    slug = slug,
    lang = text(lang.name, NAME_MAX),
    lang_name = text(lang.verboseName, NAME_MAX),
    status = number(answer.statusCode),
    runtime = text(answer.runtimeDisplay, NAME_MAX),
    memory = text(answer.memoryDisplay, NAME_MAX),
    runtime_beats = number(answer.runtimePercentile),
    memory_beats = number(answer.memoryPercentile),
    timestamp = tonumber(digits(answer.timestamp)),
    runtime_error = said(answer.runtimeError),
    compile_error = said(answer.compileError),
    last_input = said(answer.lastTestcase),
    output = said(answer.codeOutput),
    expected = said(answer.expectedOutput),
    stdout = said(answer.stdOutput),
    passed = number(answer.totalCorrect),
    total = number(answer.totalTestcases),
  }
end)

-------------------------------------------------------------------------------------------------- editorial

---@class user.leetcode.Editorial
---@field absent boolean? the problem has none
---@field locked boolean? it is for an account with Premium, which this one is not
---@field title string?
---@field content string? LeetCode's Markdown

M.editorial = {}

---@param slug string
function M.editorial.request(slug)
  return [[
query officialSolution($questionSlug: String!) {
  ugcArticleOfficialSolutionArticle(questionSlug: $questionSlug) {
    uuid
    title
    canSee
    hasVideoArticle
    content
  }
}]],
    { questionSlug = slug }
end

---@return user.leetcode.Editorial? model
---@return string? bad_field
M.editorial.read = careful(function(data)
  local answer = data.ugcArticleOfficialSolutionArticle
  if absent(answer) then return { absent = true } end
  if type(answer) ~= "table" then return nil, "ugcArticleOfficialSolutionArticle" end
  -- (a locked editorial's content, should LeetCode send a part of it, is not shown)
  if answer.canSee == false then return { locked = true } end
  local content = text(answer.content, TEXT_MAX)
  if not content then return nil, "ugcArticleOfficialSolutionArticle.content" end
  return { title = text(answer.title, NAME_MAX), content = content }
end)

---@class user.leetcode.CodeOfLanguage
---@field lang string LeetCode's slug of the language
---@field code string

--- (`partial`: an answer with errors is read all the same; LeetCode sends the blocks it could find.)
M.playground = { partial = true }

--- Whether `id` has the form of a playground's id, as an editorial's code block names it.
---@param id any
---@return boolean
function M.playground.is_id(id) return type(id) == "string" and #id <= 32 and id:match "^[%w_%-]+$" ~= nil end

--- One request for the code of the editorial's code blocks `ids` (at most PLAYGROUND_MAX), as the website loads
--- them all when the page opens.
---@param ids string[]
function M.playground.request(ids)
  assert(#ids >= 1 and #ids <= M.PLAYGROUND_MAX, "1 to PLAYGROUND_MAX code blocks a request")
  local declared, fields, variables = {}, {}, {}
  for i, id in ipairs(ids) do
    assert(M.playground.is_id(id), "a playground id")
    declared[i] = ("$u%d: String!"):format(i)
    fields[i] = ("  p%d: allPlaygroundCodes(uuid: $u%d) { langSlug code }"):format(i, i)
    variables["u" .. i] = id
  end
  return ("query playgroundCodes(%s) {\n%s\n}"):format(table.concat(declared, ", "), table.concat(fields, "\n")),
    variables
end

--- The code of each of `ids`, by id: a list per block, or false for a block LeetCode sent no code for.
---@param ids string[] as the request was made with
---@return table<string, user.leetcode.CodeOfLanguage[]|false>? model
---@return string? bad_field
M.playground.read = careful(function(data, ids)
  local blocks = {}
  for i, id in ipairs(ids) do
    local codes = {}
    for _, item in ipairs(list(data["p" .. i]) or {}) do
      local lang, code = type(item) == "table" and text(item.langSlug, NAME_MAX), nil
      if lang then code = text(item.code, TEXT_MAX) end
      if lang and code then codes[#codes + 1] = { lang = lang, code = code } end
    end
    blocks[id] = #codes > 0 and codes or false
  end
  return blocks
end)

------------------------------------------------------------------------------------------ community solutions

---@class user.leetcode.SolutionRow
---@field id string the topic's id, digits
---@field title string
---@field slug string? for its page on the website; nil when it has not the form of one
---@field votes integer
---@field views integer?
---@field date string? "2026-01-31"
---@field author string?
---@field tags string[] slugs: topics and languages

---@class user.leetcode.SolutionList
---@field rows user.leetcode.SolutionRow[]
---@field total integer? how many LeetCode says there are

M.solution_list = {}

---@param slug string
---@param skip integer how many rows are loaded already
---@param order "votes"|"recent"
---@param tag string? a language's slug, for solutions in that language only
function M.solution_list.request(slug, skip, order, tag)
  -- (the order is one of two fixed words, written into the text: the name of its GraphQL type was not verified)
  local order_by = assert(M.ORDERS[order], "an order of ORDERS")
  return ([[
query communitySolutions($questionSlug: String!, $skip: Int!, $first: Int!, $tagSlugs: [String!]) {
  ugcArticleSolutionArticles(questionSlug: $questionSlug, skip: $skip, first: $first, orderBy: %s, tagSlugs: $tagSlugs) {
    totalNum
    edges {
      node {
        topicId
        title
        slug
        hitCount
        createdAt
        reactions { count reactionType }
        tags { slug }
        author { userName }
      }
    }
  }
}]]):format(order_by),
    { questionSlug = slug, skip = skip, first = M.SOLUTIONS_PAGE, tagSlugs = { tag } }
end

local function upvotes(reactions)
  for _, reaction in ipairs(list(reactions) or {}) do
    if type(reaction) == "table" and reaction.reactionType == "UPVOTE" then return number(reaction.count) or 0 end
  end
  return 0
end

local function author_name(author) return type(author) == "table" and text(author.userName, NAME_MAX) or nil end

---@return user.leetcode.SolutionList? model
---@return string? bad_field
M.solution_list.read = careful(function(data)
  local answer = data.ugcArticleSolutionArticles
  if type(answer) ~= "table" then return nil, "ugcArticleSolutionArticles" end
  local edges = list(answer.edges)
  if not edges then return nil, "ugcArticleSolutionArticles.edges" end
  local rows = {}
  for i, edge in ipairs(edges) do
    local path = ("ugcArticleSolutionArticles.edges[%d].node"):format(i)
    local node = type(edge) == "table" and edge.node
    if type(node) ~= "table" then return nil, path end
    local slug = text(node.slug, NAME_MAX)
    local date = text(node.createdAt, NAME_MAX)
    local tags = {}
    for _, tag in ipairs(list(node.tags) or {}) do
      local tag_slug = type(tag) == "table" and text(tag.slug, NAME_MAX)
      if tag_slug then tags[#tags + 1] = tag_slug end
    end
    local row = {
      id = digits(node.topicId),
      title = text(node.title, NAME_MAX),
      slug = slug and slug:match "^[%w%-]+$" and slug or nil,
      votes = upvotes(node.reactions),
      views = number(node.hitCount),
      date = date and date:match "^%d%d%d%d%-%d%d%-%d%d" or nil,
      author = author_name(node.author),
      tags = tags,
    }
    if not row.id then return nil, path .. ".topicId" end
    if not row.title then return nil, path .. ".title" end
    rows[i] = row
  end
  return { rows = rows, total = number(answer.totalNum) }
end)

---@class user.leetcode.Solution
---@field absent boolean? LeetCode sent none: it may have been deleted
---@field title string?
---@field content string? its author's Markdown
---@field author string?
---@field votes integer?
---@field date string?

M.solution = {}

---@param id string digits (a row's id)
function M.solution.request(id)
  assert(digits(id), "a solution's id is digits")
  return [[
query communitySolution($topicId: ID!) {
  ugcArticleSolutionArticle(topicId: $topicId) {
    title
    createdAt
    content
    author { userName }
    reactions { count reactionType }
  }
}]],
    { topicId = id }
end

---@return user.leetcode.Solution? model
---@return string? bad_field
M.solution.read = careful(function(data)
  local answer = data.ugcArticleSolutionArticle
  if absent(answer) then return { absent = true } end
  if type(answer) ~= "table" then return nil, "ugcArticleSolutionArticle" end
  local content = text(answer.content, TEXT_MAX)
  if not content then return nil, "ugcArticleSolutionArticle.content" end
  local date = text(answer.createdAt, NAME_MAX)
  return {
    title = text(answer.title, NAME_MAX),
    content = content,
    author = author_name(answer.author),
    votes = upvotes(answer.reactions),
    date = date and date:match "^%d%d%d%d%-%d%d%-%d%d" or nil,
  }
end)

--- The names of the operations, as their query texts name them: what a stand-in for LeetCode tells them apart by.
M.OPERATIONS = {
  "submissionList",
  "submissionDetails",
  "officialSolution",
  "playgroundCodes",
  "communitySolutions",
  "communitySolution",
}

return M
