-- The lines of the views that are no articles: the rows of the Submissions and Solutions lists, and a
-- submission's page. Every text of LeetCode's in them is cut, made one line where it is one, and has its control
-- and invisible characters removed or spelled out (lua/user/leetcode/untrusted.lua); in a submission's page,
-- which is highlighted as Markdown, such text stands only inside a code fence. Knows nothing of buffers, of
-- requests or of leetcode.nvim: the time is passed in.
local languages = require "user.leetcode.pane.languages"
local untrusted = require "user.leetcode.untrusted"

local M = {}

---@class user.leetcode.pane.Mark a highlight: `row` and `col` from 0; `end_col` -1 for the line's end
---@field row integer
---@field col integer
---@field end_col integer
---@field group string
---@field over boolean? drawn over tree-sitter's colours

local TITLE_MAX_WIDTH = 70

--- The column a solution's title starts in, after its votes: where the rest of a row that the window wraps
--- goes on.
M.SOLUTION_TITLE_COLUMN = 9

-- LeetCode's text `text` as a piece of a line of ours: one line, of at most `max_bytes`.
local function piece(text, max_bytes) return untrusted.one_line(untrusted.strip_controls(text or ""), max_bytes) end

local function width(text) return vim.api.nvim_strwidth(text) end

local function padded(text, columns) return text .. (" "):rep(math.max(columns - width(text), 0)) end

-- `text` cut to `columns` display columns, with an ellipsis when it was longer.
local function fitted(text, columns)
  if width(text) <= columns then return text end
  local kept = ""
  for _, char in ipairs(vim.fn.split(text, "\\zs")) do
    if width(kept .. char) > columns - 1 then break end
    kept = kept .. char
  end
  return kept .. "…"
end

--- How long ago `timestamp` (seconds) was at `now`, as the website says it; the local date for more than a day
--- but one.
---@param timestamp integer
---@param now integer
---@return string
function M.ago(timestamp, now)
  local seconds = math.max(now - timestamp, 0)
  if seconds < 60 then return "just now" end
  if seconds < 3600 then return ("%d min ago"):format(math.floor(seconds / 60)) end
  if seconds < 2 * 3600 then return "1 hour ago" end
  if seconds < 86400 then return ("%d hours ago"):format(math.floor(seconds / 3600)) end
  if seconds < 2 * 86400 then return "yesterday" end
  return os.date("%Y-%m-%d", timestamp) --[[@as string]]
end

--- A count as the website shortens it: 950, 1.2K, 2.4M.
---@param count number
---@return string
function M.short_count(count)
  if count < 1000 then return ("%d"):format(count) end
  if count < 1000000 then return ("%.1fK"):format(count / 1000) end
  return ("%.1fM"):format(count / 1000000)
end

-- The language LeetCode calls by one of the names given (a shown name, a slug; nils between them) as shown, and
-- what it is in languages.lua. One that is not known there is shown by its letters alone, which are no Markdown.
local function language(...)
  local unknown = ""
  for i = 1, select("#", ...) do
    local name = select(i, ...)
    local known = languages.find(name)
    if known then return known.name, known end
    if type(name) == "string" and unknown == "" then unknown = (piece(name, 24):gsub("[^%w %-+#]", "")) end
  end
  return unknown, nil
end

local VERDICT_GROUPS = { accepted = "DiagnosticOk", pending = "DiagnosticWarn", failed = "DiagnosticError" }
local VERDICT_SIGNS = { accepted = "✓", pending = "…", failed = "✗" }

-- Whether a submission was accepted, is being judged, or failed.
local function outcome(status, pending)
  if pending or status == nil then return "pending" end
  return status == 10 and "accepted" or "failed"
end

--- The rows of the Submissions list, one line each, and their highlights.
---@param rows user.leetcode.SubmissionRow[]
---@param now integer
---@return string[] lines
---@return user.leetcode.pane.Mark[] marks
function M.submission_rows(rows, now)
  local cells, widths = {}, { 0, 0, 0, 0 }
  for i, row in ipairs(rows) do
    local result = outcome(row.status, row.pending)
    cells[i] = {
      VERDICT_SIGNS[result] .. " " .. piece(row.status_text, 40),
      (language(row.lang_name, row.lang)),
      piece(row.runtime or "", 20),
      piece(row.memory or "", 20),
      M.ago(row.timestamp, now),
      result = result,
    }
    for column = 1, 4 do
      widths[column] = math.max(widths[column], width(cells[i][column]))
    end
  end
  local lines, marks = {}, {}
  for i, cell in ipairs(cells) do
    local parts = {}
    for column = 1, 4 do
      parts[column] = padded(cell[column], widths[column])
    end
    parts[5] = cell[5]
    lines[i] = table.concat(parts, "  ")
    marks[#marks + 1] = { row = i - 1, col = 0, end_col = #cell[1], group = VERDICT_GROUPS[cell.result] }
    marks[#marks + 1] = { row = i - 1, col = #lines[i] - #cell[5], end_col = -1, group = "Comment" }
  end
  return lines, marks
end

--- The rows of the Solutions list, one line each, and their highlights.
---@param rows user.leetcode.SolutionRow[]
---@return string[] lines
---@return user.leetcode.pane.Mark[] marks
function M.solution_rows(rows)
  local lines, marks = {}, {}
  for i, row in ipairs(rows) do
    local votes = padded("▲ " .. M.short_count(row.votes), M.SOLUTION_TITLE_COLUMN)
    local title = fitted(piece(row.title, 300), TITLE_MAX_WIDTH)
    local about = { piece(row.author or "", 40) }
    if row.views then about[#about + 1] = M.short_count(row.views) .. " views" end
    about[#about + 1] = row.date
    if #row.tags > 0 then
      about[#about + 1] =
        table.concat(vim.tbl_map(function(tag) return piece(tag, 24) end, vim.list_slice(row.tags, 1, 6)), " ")
    end
    local tail = "   " .. table.concat(vim.tbl_filter(function(text) return text ~= "" end, about), " · ")
    lines[i] = votes .. title .. tail
    marks[#marks + 1] = { row = i - 1, col = 0, end_col = #votes, group = "Comment" }
    marks[#marks + 1] = { row = i - 1, col = #votes, end_col = #votes + #title, group = "Title" }
    marks[#marks + 1] = { row = i - 1, col = #votes + #title, end_col = -1, group = "Comment" }
  end
  return lines, marks
end

-- `text` inside a code fence longer than any run of backticks in it, which so cannot close it; `info` is the
-- fence's language, one of ours.
local function fenced(text, info)
  local shown = vim.tbl_map(untrusted.show_invisible, vim.split(untrusted.strip_controls(text), "\n", { plain = true }))
  if #shown > 1 and shown[#shown] == "" then shown[#shown] = nil end
  local longest = 0
  for _, line in ipairs(shown) do
    for run in line:gmatch "`+" do
      longest = math.max(longest, #run)
    end
  end
  local fence = ("`"):rep(math.max(3, longest + 1))
  return vim.list_extend(vim.list_extend({ fence .. (info or "") }, shown), { fence })
end

-- A percentage of submissions beaten, coloured as leetcode.nvim colours it (lua/leetcode-ui/renderer/result.lua).
local function beats_group(percent)
  if percent >= 50 then return "DiagnosticOk" end
  return percent < 10 and "DiagnosticError" or "DiagnosticWarn"
end

---@class user.leetcode.pane.SubmissionPage
---@field lines string[]
---@field marks user.leetcode.pane.Mark[]
---@field input string[]? the input it failed at, to use as a testcase
---@field parser string? the tree-sitter language of its code

--- A submission's page, as Markdown: the verdict, when and in what, how it did, what it failed at, its code.
--- `verdict` is LeetCode's name of the verdict as the list had it; `labels` are the names of the problem's
--- parameters, when it names them all.
---@param detail user.leetcode.Submission
---@param verdict string?
---@param labels string[]?
---@param now integer
---@return user.leetcode.pane.SubmissionPage
function M.submission(detail, verdict, labels, now)
  local lines, marks = {}, {}
  local function add(...) vim.list_extend(lines, { ... }) end
  local function section(title, text, info)
    if not text then return end
    add("", "### " .. title)
    vim.list_extend(lines, fenced(text, info))
  end

  local result = outcome(detail.status, false)
  -- (in a heading, which is Markdown: only the letters of LeetCode's word for it)
  local words = verdict and vim.trim(piece(verdict, 40):gsub("[^%w %-]", "")) or ""
  if words == "" then words = result == "pending" and "Still judging" or ("Status %d"):format(detail.status or 0) end
  add(("## %s %s"):format(VERDICT_SIGNS[result], words))
  marks[#marks + 1] = { row = 0, col = 3, end_col = -1, group = VERDICT_GROUPS[result], over = true }

  local name, known = language(detail.lang_name, detail.lang)
  local about = { name }
  if detail.passed and detail.total then
    about[#about + 1] = ("%d / %d testcases passed"):format(detail.passed, detail.total)
  end
  if detail.timestamp then
    about[#about + 1] = ("%s (%s)"):format(os.date("%Y-%m-%d %H:%M", detail.timestamp), M.ago(detail.timestamp, now))
  end
  add(table.concat(vim.tbl_filter(function(text) return text ~= "" end, about), " · "))
  if result == "pending" then add("", "LeetCode is still judging this submission. R looks again.") end

  for _, measure in ipairs {
    { "Runtime", detail.runtime, detail.runtime_beats },
    { "Memory", detail.memory, detail.memory_beats },
  } do
    local label, value, beats = unpack(measure, 1, 3)
    if value and value ~= "" and result == "accepted" then
      if lines[#lines] ~= "" and not lines[#lines]:match "^%*%*" then add "" end
      local line = ("**%s** `%s`"):format(label, (piece(value, 40):gsub("`", "'")))
      if beats then
        local said = (" · beats %.1f%%"):format(beats)
        marks[#marks + 1] = { row = #lines, col = #line, end_col = -1, group = beats_group(beats), over = true }
        line = line .. said
      end
      -- (two spaces: a line break in Markdown)
      add(line .. "  ")
    end
  end

  local input
  if detail.last_input then
    input = vim.tbl_map(
      untrusted.show_invisible,
      vim.split(untrusted.strip_controls(detail.last_input), "\n", { plain = true })
    )
    if input[#input] == "" then input[#input] = nil end
    local shown = input
    if labels and #labels == #input then
      shown = {}
      for i, value in ipairs(input) do
        shown[i] = ("%s = %s"):format(labels[i], value)
      end
    end
    section("Last executed input", table.concat(shown, "\n"))
  end
  section("Output", detail.output)
  section("Expected", detail.expected)
  section("Stdout", detail.stdout)
  section("Runtime error", detail.runtime_error)
  section("Compile error", detail.compile_error)
  section("Code", detail.code, known and known.parser or nil)
  return { lines = lines, marks = marks, input = input, parser = known and known.parser or nil }
end

return M
