-- The shape and rules of a problem's testcases: how many lines one case has and what each line is called, whether
-- a set of cases may be sent, the text that is sent, and the raw "Source" form of the cases. A case is a list of
-- lines, one value per line, as LeetCode's `data_input` has them. Knows nothing of buffers or of leetcode.nvim,
-- and loads in a Neovim without the configuration (tests/leetcode_cases.lua).
local M = {}

--- The most cases sent in one run, and the largest text sent. Both are this configuration's own limits: LeetCode's
--- are not known.
M.MAX_CASES = 20
M.MAX_BYTES = 1024 * 1024

local LABEL_MAX_BYTES = 32

---@class user.leetcode.panel.Shape
---@field lines integer? how many lines one case has; nil when that is not known (a problem whose input is free text, examples that disagree): the cases are then one text, edited raw
---@field labels string[]? what each line's value is called, when the problem names them all
---@field examples string[][] LeetCode's example cases

---@class user.leetcode.panel.Problem what keeps a set of cases from being sent
---@field text string a sentence of fixed words and numbers
---@field case integer? the case it is in
---@field line integer? the line of that case it is at
---@field json boolean? the line is no JSON value

local function is_blank(line) return line:match "^%s*$" ~= nil end

-- A parameter's name as a label: an identifier (spelled out: %w follows the locale) of a sane length. The name
-- comes from LeetCode's answer and is drawn into the panel.
local function is_label(name)
  return type(name) == "string" and #name <= LABEL_MAX_BYTES and name:match "^[A-Za-z_][0-9A-Za-z_]*$" ~= nil
end

-- How many lines a case has by the problem's metadata, and their names (nil when one is no label); nothing for
-- metadata that describes neither a function nor a class.
local function described(meta)
  if type(meta) ~= "table" then return nil end
  -- (a class is driven by two lists: the method names, and the arguments of each call)
  if meta.systemdesign == true then return 2, { "operations", "arguments" } end
  local params = meta.params
  if type(params) ~= "table" or not vim.islist(params) or #params == 0 then return nil end
  local names = {}
  for _, param in ipairs(params) do
    if type(param) ~= "table" or not is_label(param.name) then return #params, nil end
    names[#names + 1] = param.name
  end
  return #params, names
end

--- The shape of a problem's cases, from its example cases (each one case's lines joined by newlines) and its
--- decoded metadata (anything else when LeetCode sent none that could be read). The number of lines is known only
--- for a problem that takes a function's arguments or a class's calls, whose examples all have the same number.
---@param examples string[]
---@param meta any
---@return user.leetcode.panel.Shape
function M.shape(examples, meta)
  local cases = {}
  for _, example in ipairs(examples) do
    -- (as leetcode.nvim cuts them: lua/leetcode-ui/popup/console/testcase.lua, populate)
    cases[#cases + 1] = vim.split(example, "\n", { trimempty = true })
  end
  local expected, names = described(meta)
  local lines = expected
  if expected and #cases > 0 then
    lines = #cases[1]
    for _, case in ipairs(cases) do
      if #case ~= lines then lines = nil end
    end
  end
  if lines == 0 then lines = nil end
  return { lines = lines, labels = (names and #names == lines) and names or nil, examples = cases }
end

local function plural(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

--- Whether `cases` may be sent: 1 to MAX_CASES cases, each of the shape's number of lines, none of them blank,
--- together at most MAX_BYTES; and with `json`, every line a JSON value or a line of an example (LeetCode writes
--- its inputs as JSON values; its own examples are taken as they are). Without a known number of lines only the
--- counts and the size are checked. The first problem found is returned, by rule and then by case.
---@param cases string[][]
---@param shape user.leetcode.panel.Shape
---@param json boolean?
---@return true? valid
---@return user.leetcode.panel.Problem? problem
function M.validate(cases, shape, json)
  if #cases == 0 then return nil, { text = "A run needs at least one testcase." } end
  if #cases > M.MAX_CASES then return nil, { text = ("At most %d testcases."):format(M.MAX_CASES) } end
  if shape.lines then
    for c, lines in ipairs(cases) do
      if #lines ~= shape.lines then
        return nil,
          {
            case = c,
            line = math.min(#lines, shape.lines + 1),
            text = ("Case %d has %s; this problem takes %d."):format(c, plural(#lines, "line"), shape.lines),
          }
      end
    end
  end
  for c, lines in ipairs(cases) do
    for l, line in ipairs(lines) do
      if is_blank(line) then return nil, { case = c, line = l, text = ("Case %d, line %d is empty."):format(c, l) } end
    end
  end
  if json and shape.lines then
    local from_example = {}
    for _, example in ipairs(shape.examples) do
      for _, line in ipairs(example) do
        from_example[line] = true
      end
    end
    for c, lines in ipairs(cases) do
      for l, line in ipairs(lines) do
        if not from_example[line] and not pcall(vim.json.decode, line) then
          return nil,
            {
              case = c,
              line = l,
              json = true,
              text = ("Case %d, line %d is not a JSON value (check brackets, commas and quotes)."):format(c, l),
            }
        end
      end
    end
  end
  if #M.serialise(cases) > M.MAX_BYTES then return nil, { text = "The testcases are larger than 1 MiB." } end
  return true
end

--- The text LeetCode is sent for `cases`: every line of every case, in order, one per line. LeetCode cuts it into
--- cases by the problem's number of parameters. (As leetcode.nvim's console builds it:
--- lua/leetcode-ui/popup/console/testcase.lua, content.)
---@param cases string[][]
---@return string
function M.serialise(cases)
  local all = {}
  for _, lines in ipairs(cases) do
    vim.list_extend(all, lines)
  end
  return table.concat(all, "\n")
end

--- The raw form of `cases`: their lines, with one empty line between two cases, and the row (from 1) each case
--- starts at.
---@param cases string[][]
---@return string[] lines
---@return integer[] first_rows
function M.source(cases)
  local lines, first_rows = {}, {}
  for c, case in ipairs(cases) do
    if c > 1 then lines[#lines + 1] = "" end
    first_rows[c] = #lines + 1
    vim.list_extend(lines, case)
  end
  return lines, first_rows
end

--- The cases of the raw form `lines`. Blank lines are only for the eye, as to LeetCode: the others are cut into
--- cases of the shape's number of lines; without a known number they are one case (none when there are no lines).
---@param lines string[]
---@param shape user.leetcode.panel.Shape
---@return string[][]? cases
---@return user.leetcode.panel.Problem? problem
function M.parse_source(lines, shape)
  local kept = vim.tbl_filter(function(line) return not is_blank(line) end, lines)
  if not shape.lines then return #kept > 0 and { kept } or {} end
  if #kept % shape.lines ~= 0 then
    return nil,
      { text = ("The source has %s; this problem takes %d per case."):format(plural(#kept, "line"), shape.lines) }
  end
  local cases = {}
  for first = 1, #kept, shape.lines do
    cases[#cases + 1] = vim.list_slice(kept, first, first + shape.lines - 1)
  end
  return cases
end

--- Which case of the raw form `lines` the row `row` (from 1) is in: the one its line belongs to, or for a blank
--- line the one that follows; never more than the number of cases (at least 1). 1 without a known number of
--- lines.
---@param lines string[]
---@param row integer
---@param shape user.leetcode.panel.Shape
---@return integer
function M.source_case_at(lines, row, shape)
  if not shape.lines then return 1 end
  local before, total = 0, 0
  for r, line in ipairs(lines) do
    if not is_blank(line) then
      total = total + 1
      if r < row then before = before + 1 end
    end
  end
  local count = math.max(1, math.ceil(total / shape.lines))
  return math.min(math.floor(before / shape.lines) + 1, count)
end

--- Whether `lines` can be one case of `shape`.
---@param lines string[]
---@param shape user.leetcode.panel.Shape
---@return boolean
function M.fits(lines, shape) return shape.lines == nil or #lines == shape.lines end

return M
