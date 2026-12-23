-- Where the expected output of a testcase comes from for a local run, which has no judge: what LeetCode answered
-- for that input earlier in this Neovim session (in memory only: nothing is asked), else the description's
-- examples. Both are untrusted text, compared and shown as text; both are read in time linear in their length. Pure
-- Lua: it loads in a Neovim without the configuration.
local M = {}

--- How many outputs are remembered for one problem, and the largest that is.
M.MAX_REMEMBERED = 200
M.MAX_BYTES = 64 * 1024
-- A description longer than this is not read, nor are more examples of one: far more than LeetCode's have.
local MAX_HTML_BYTES, MAX_EXAMPLES = 128 * 1024, 20

local SOURCES = { run = "LeetCode's run", submission = "LeetCode's submission" }

---@type table<string, { keys: string[], outputs: table<string, { text: string, source: string }> }>
local remembered = {} -- by the problem's slug

--- `text`, a JSON value as LeetCode writes it, without the white space outside its strings: two texts of one
--- value are then the same text.
---@param text string
---@return string
function M.canonical(text)
  local out, in_string, escaped = {}, false, false
  for char in text:gmatch "." do
    if in_string then
      out[#out + 1] = char
      if escaped then
        escaped = false
      elseif char == "\\" then
        escaped = true
      elseif char == '"' then
        in_string = false
      end
    elseif not char:match "%s" then
      out[#out + 1] = char
      in_string = char == '"'
    end
  end
  return table.concat(out)
end

-- What an input, as its `canonical` lines, is remembered by: a hash, as an input can have a hundred thousand numbers.
local function key_of(canonical) return vim.fn.sha256(table.concat(canonical, "\n")) end

--- Remembers that LeetCode expects `expected` for the input `lines` of the problem `slug`; `source` is "run"
--- or "submission".
---@param slug string
---@param lines string[]
---@param expected string
---@param source "run"|"submission"
function M.remember(slug, lines, expected, source)
  assert(SOURCES[source], source)
  if #expected > M.MAX_BYTES then return end
  local store = remembered[slug] or { keys = {}, outputs = {} }
  remembered[slug] = store
  local key = key_of(vim.tbl_map(M.canonical, lines))
  if not store.outputs[key] then
    store.keys[#store.keys + 1] = key
    if #store.keys > M.MAX_REMEMBERED then store.outputs[table.remove(store.keys, 1)] = nil end
  end
  store.outputs[key] = { text = expected, source = SOURCES[source] }
end

local ENTITIES = { quot = '"', lt = "<", gt = ">", nbsp = " ", apos = "'" }

local LINE_TAGS = { p = true, pre = true, div = true, br = true }

-- The description `html` as text: a line where a block starts or ends, no tags, entities as their characters.
local function text_of(html)
  local parts, at = {}, 1
  while true do
    local open = html:find("<", at, true)
    local close = open and html:find(">", open, true)
    if not close then break end
    parts[#parts + 1] = html:sub(at, open - 1)
    local name = html:sub(open + 1, math.min(close - 1, open + 5)):match "^/?(%a+)"
    if name and LINE_TAGS[name:lower()] then parts[#parts + 1] = "\n" end
    at = close + 1
  end
  parts[#parts + 1] = html:sub(at)
  local text = table.concat(parts)
  text = text:gsub("&#x(%x%x?%x?%x?%x?);", function(hex) return vim.fn.nr2char(tonumber(hex, 16)) end)
  text = text:gsub("&#(%d%d?%d?%d?%d?%d?);", function(digits) return vim.fn.nr2char(tonumber(digits)) end)
  -- (the ampersand last: "&amp;lt;" is the text "&lt;")
  return (text:gsub("&(%a+);", function(name) return ENTITIES[name] end):gsub("&amp;", "&"))
end

-- The pieces of `text` between its commas that are outside brackets and strings.
local function top_level(text)
  local parts, depth, in_string, escaped, start = {}, 0, false, false, 1
  for i = 1, #text do
    local char = text:sub(i, i)
    if in_string then
      if escaped then
        escaped = false
      elseif char == "\\" then
        escaped = true
      elseif char == '"' then
        in_string = false
      end
    elseif char == '"' then
      in_string = true
    elseif char == "[" or char == "{" then
      depth = depth + 1
    elseif char == "]" or char == "}" then
      depth = depth - 1
    elseif char == "," and depth == 0 then
      parts[#parts + 1] = text:sub(start, i - 1)
      start = i + 1
    end
  end
  parts[#parts + 1] = text:sub(start)
  return parts
end

---@class user.leetcode.localrun.Example an example of the description
---@field number integer which example it is
---@field output string canonical
---@field named { name: string, value: string }[]? "nums = [1,2], k = 3"
---@field lines string[]? an input written as lines, each canonical

--- The examples of the description `html`: each "Input" up to its "Output", whose value is the rest of that
--- line or the next line; the first MAX_EXAMPLES. What cannot be read gives no example.
---@param html any
---@return user.leetcode.localrun.Example[]
function M.examples(html)
  if type(html) ~= "string" or #html > MAX_HTML_BYTES then return {} end
  local found, input = {}, nil
  local wants_output = false
  for _, line in ipairs(vim.split(text_of(html), "\n", { plain = true })) do
    line = vim.trim(line)
    local after_input = line:match "^Input:?%s*(.*)$"
    local after_output = line:match "^Output:?%s*(.*)$"
    if wants_output and line ~= "" then
      found[#found].output, wants_output = M.canonical(line), false
    elseif #found == MAX_EXAMPLES and not wants_output then
      break
    elseif after_input then
      input = after_input ~= "" and { after_input } or {}
    elseif after_output and input then
      local example = { number = #found + 1, output = M.canonical(after_output) }
      if #input == 1 and input[1]:match "^[%a_][%w_]*%s*=" then
        example.named = {}
        for _, part in ipairs(top_level(input[1])) do
          local name, value = part:match "^%s*([%a_][%w_]*)%s*=(.*)$"
          example.named[#example.named + 1] = { name = name or "", value = M.canonical(value or "") }
        end
      else
        example.lines = vim.tbl_map(M.canonical, input)
      end
      found[#found + 1] = example
      input, wants_output = nil, after_output == ""
    elseif input and line ~= "" then
      input[#input + 1] = line
    end
  end
  return vim.tbl_filter(function(example) return example.output ~= "" end, found)
end

-- Whether `example` is the case with the `canonical` lines, of a problem whose parameters are called `names` (nil for
-- a class).
local function is_case(example, names, canonical)
  if example.named then
    if not names or #example.named ~= #names or #canonical ~= #names then return false end
    for i, pair in ipairs(example.named) do
      if pair.name ~= names[i] or pair.value ~= canonical[i] then return false end
    end
    return true
  end
  return vim.deep_equal(example.lines, canonical)
end

--- The output LeetCode expects for the case `lines` of the problem `slug`, and where it is from: what
--- LeetCode answered in this session, else one of the description's `examples`. `names` are the parameters'
--- names, for a function. Nil when it is not known.
---@param slug string
---@param examples user.leetcode.localrun.Example[]
---@param names string[]?
---@param lines string[]
---@return string? expected
---@return string? source
function M.find(slug, examples, names, lines)
  local canonical = vim.tbl_map(M.canonical, lines)
  local known = remembered[slug] and remembered[slug].outputs[key_of(canonical)]
  if known then return known.text, known.source end
  for _, example in ipairs(examples) do
    if is_case(example, names, canonical) then
      return example.output, ("the description's Example %d"):format(example.number)
    end
  end
end

local ANY_ORDER = { "in any order" }
local MANY_ANSWERS = { "return any of them", "any valid answer", "any one of them", "multiple valid answers" }

--- Whether the description `html` says that the answer may be in any order, and that there are several.
---@param html any
---@return boolean any_order
---@return boolean many_answers
function M.flags(html)
  if type(html) ~= "string" or #html > MAX_HTML_BYTES then return false, false end
  -- (the words can be in tags of their own, and broken over lines)
  local text = text_of(html):lower():gsub("%s+", " ")
  local function says(phrases)
    return vim.iter(phrases):any(function(phrase) return text:find(phrase, 1, true) ~= nil end)
  end
  return says(ANY_ORDER), says(MANY_ANSWERS)
end

--- Forgets what LeetCode answered: for tests.
function M.reset() remembered = {} end

return M
