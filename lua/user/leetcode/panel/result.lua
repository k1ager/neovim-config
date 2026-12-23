-- What the Test Result tab shows, as data: LeetCode's answer to a run or a submission made into a model, and the
-- models of the states before there is an answer (a local run's are made in lua/user/leetcode/localrun/report.lua).
-- Every field of an answer is untrusted: one of the wrong type counts as absent, and every text is cut to a size and
-- has its invisible characters spelled out (lua/user/leetcode/untrusted.lua). Knows nothing of buffers or of
-- leetcode.nvim, and loads in a Neovim without the configuration (tests/leetcode_cases.lua).
local cases = require "user.leetcode.panel.cases"
local untrusted = require "user.leetcode.untrusted"

local M = {}

--- How much of one field of an answer is shown.
M.FIELD_MAX_BYTES = 64 * 1024
M.FIELD_MAX_LINES = 2000
-- A text shown inside a line of ours: a verdict, a runtime.
local SHORT_MAX_BYTES = 200

---@alias user.leetcode.panel.Kind "run"|"submission"|"local"

---@class user.leetcode.panel.Sent what a run or submission was sent with
---@field kind "run"|"submission"
---@field cases string[][] the cases a run was sent with (none for a submission)
---@field shape user.leetcode.panel.Shape

---@class user.leetcode.panel.Block the texts of one case
---@field input string[]? its lines
---@field labelled boolean? whether the input's lines are the shape's, and so take its labels
---@field output string[]?
---@field expected string[]?
---@field stdout string[]?
---@field pass boolean? nil when LeetCode did not say
---@field status string? a local run's: what became of the case
---@field notes string[]? a local run's: sentences of ours below the status
---@field expected_source string? a local run's: where the expected output is from, in words of ours
---@field error_lines string[]? a local run's: the error that ended the case
---@field frames user.leetcode.panel.Frame[]? a local run's: the solution's lines the error went through, the innermost last

---@class user.leetcode.panel.Frame
---@field line integer? the line of the solution's file; nil for a remark between two frames
---@field text string

---@class user.leetcode.panel.Model
---@field kind user.leetcode.panel.Kind
---@field class "accepted"|"failed"|"limit"|"error"|"unknown"|"waiting"|"local"
---@field verdict string the words after "Run: " or "Submission: "
---@field runtime string?
---@field memory string?
---@field runtime_beats number? the percentage of submissions this one is faster than
---@field memory_beats number?
---@field passed integer? how many of LeetCode's testcases passed, of `total`
---@field total integer?
---@field cases user.leetcode.panel.Block[] a run's cases
---@field first_failed integer? the first of `cases` that did not pass
---@field last user.leetcode.panel.Block? the case a submission ended at
---@field last_input string[]? that case's input as LeetCode sent it, to use as a testcase
---@field error_lines string[]? a compile or runtime error
---@field frames user.leetcode.panel.Frame[]? the solution's line that error is at
---@field stdout string[]? what was printed before a run ended in an error or at a limit
---@field notes string[] sentences of ours below the header

local function text(value) return type(value) == "string" and value or nil end

local function integer(value) return type(value) == "number" and value % 1 == 0 and value >= 0 and value or nil end

local function number(value) return type(value) == "number" and value == value and value or nil end

-- `value` when it is a list of strings.
local function texts(value)
  if type(value) ~= "table" or not vim.islist(value) then return nil end
  for _, item in ipairs(value) do
    if type(item) ~= "string" then return nil end
  end
  return value
end

local function shown(value) return value and untrusted.lines(value, M.FIELD_MAX_BYTES, M.FIELD_MAX_LINES) or nil end

local function short(value) return value and untrusted.one_line(value, SHORT_MAX_BYTES) or nil end

-- What was printed, or nil when nothing was.
local function printed(value)
  if value == nil or value == "" then return nil end
  return shown(value)
end

-- A field that is a text, or a list of texts to join.
local function text_or_texts(value)
  local list = texts(value)
  return list and table.concat(list, "\n") or text(value)
end

-- The lines of an input LeetCode sent back, as it cuts them.
local function input_lines(value) return vim.split(value, "\n", { plain = true, trimempty = true }) end

-- The cases of a judged run. How many: the cases sent when their number is known, else what LeetCode counted.
local function run_blocks(item, sent)
  local outputs, expected = texts(item.code_answer) or {}, texts(item.expected_code_answer) or {}
  local printed_list = texts(item.std_output_list) or {}
  local compared = text(item.compare_result) or ""
  local count = sent.shape.lines and #sent.cases or integer(item.total_testcases) or #compared
  local blocks, first_failed = {}, nil
  for i = 1, math.min(count, cases.MAX_CASES) do
    local mark = compared:sub(i, i)
    local pass = nil
    if mark == "1" or mark == "0" then pass = mark == "1" end
    local input = sent.shape.lines and sent.cases[i] or nil
    blocks[i] = {
      input = input and vim.tbl_map(untrusted.show_invisible, input) or nil,
      labelled = input ~= nil,
      output = shown(outputs[i]),
      expected = shown(expected[i]),
      stdout = printed(printed_list[i]),
      pass = pass,
    }
    if pass == false and not first_failed then first_failed = i end
  end
  return blocks, first_failed
end

-- The case a submission ended at, when LeetCode names one.
local function last_block(item, sent)
  local raw = text(item.last_testcase)
  if not raw or raw == "" then return nil end
  local input = input_lines(raw)
  return {
    input = shown(raw),
    labelled = sent.shape.lines ~= nil and #input == sent.shape.lines,
    output = shown(text_or_texts(item.code_output)),
    expected = shown(text(item.expected_output)),
    stdout = printed(text(item.std_output)),
    pass = false,
  },
    input
end

-- What a run printed last: LeetCode gives one text per case, and an error or a limit ends the run at the last.
local function last_printed(item)
  local list = texts(item.std_output_list)
  return list and printed(list[#list]) or nil
end

--- The outputs LeetCode named in `item`, its answer to what was sent with `sent`: each with the case's lines it
--- expects it for.
---@param item table
---@param sent user.leetcode.panel.Sent
---@return { lines: string[], output: string }[]
function M.expected_outputs(item, sent)
  local found = {}
  local function add(lines, output)
    local whole = sent.shape.lines ~= nil and lines ~= nil and #lines == sent.shape.lines
    if whole and output and output ~= "" then found[#found + 1] = { lines = lines, output = output } end
  end
  if sent.kind == "submission" then
    local raw = text(item.last_testcase)
    add(raw and input_lines(raw), text(item.expected_output))
  elseif item.status_code == 10 then
    for i, output in ipairs(texts(item.expected_code_answer) or {}) do
      add(sent.cases[i], output)
    end
  end
  return found
end

--- The model of LeetCode's answer `item` (decoded JSON, with a status code) to what was sent with `sent`.
---@param item table
---@param sent user.leetcode.panel.Sent
---@return user.leetcode.panel.Model
function M.from_response(item, sent)
  local submission = sent.kind == "submission"
  local code = integer(item.status_code)
  ---@type user.leetcode.panel.Model
  local model = { kind = sent.kind, class = "unknown", verdict = "", cases = {}, notes = {} }
  model.runtime = short(text(item.status_runtime))
  if submission then
    model.memory = short(text(item.status_memory))
    model.passed, model.total = integer(item.total_correct), integer(item.total_testcases)
    if not (model.passed and model.total) then
      model.passed, model.total = nil, nil
    end
  end

  if code == 10 and submission then
    model.class, model.verdict = "accepted", "Accepted"
    model.runtime_beats, model.memory_beats = number(item.runtime_percentile), number(item.memory_percentile)
  elseif code == 10 then
    model.cases, model.first_failed = run_blocks(item, sent)
    -- (leetcode.nvim's rule, lua/leetcode/api/interpreter.lua, handle_item: every case passed)
    local accepted = (text(item.compare_result) or ""):match "^1+$" ~= nil
    model.class, model.verdict = accepted and "accepted" or "failed", accepted and "Accepted" or "Wrong Answer"
  elseif code == 11 then
    model.class, model.verdict = "failed", "Wrong Answer"
  elseif code == 12 or code == 13 or code == 14 then
    -- (which of these is the time limit is not settled: the words are LeetCode's)
    model.class, model.verdict = "limit", short(text(item.status_msg)) or "Limit Exceeded"
  elseif code == 15 then
    model.class, model.verdict = "error", short(text(item.status_msg)) or "Runtime Error"
    model.error_lines = shown(text(item.full_runtime_error) or text(item.runtime_error))
  elseif code == 16 then
    model.class, model.verdict = "error", "Internal Error"
    local said = short(text(item.status_msg))
    if said and said ~= model.verdict then model.notes[#model.notes + 1] = said end
  elseif code == 20 then
    model.class, model.verdict = "error", "Compile Error"
    model.error_lines = shown(text(item.full_compile_error) or text(item.compile_error))
  else
    model.verdict = code and ("Unknown result (status %d)"):format(code) or "Unknown result"
  end

  if code ~= 10 and code ~= 20 and code ~= 16 and code then
    if submission then
      model.last, model.last_input = last_block(item, sent)
    elseif code ~= 11 then
      model.stdout = last_printed(item)
    end
  end
  return model
end

local STAGES = { sending = "sending...", pending = "pending...", judging = "judging..." }

--- The model while there is no answer yet: the request is being sent, LeetCode has it, or is judging it.
---@param kind user.leetcode.panel.Kind
---@param stage "sending"|"pending"|"judging"
---@return user.leetcode.panel.Model
function M.waiting(kind, stage)
  return { kind = kind, class = "waiting", verdict = assert(STAGES[stage], stage), cases = {}, notes = {} }
end

--- The model of a run or submission that failed before LeetCode gave a verdict, with what is known of why (a
--- fixed text of this configuration's or of leetcode.nvim's).
---@param kind user.leetcode.panel.Kind
---@param why string
---@return user.leetcode.panel.Model
function M.failure(kind, why) return { kind = kind, class = "error", verdict = "failed", cases = {}, notes = { why } } end

--- The model of a run or submission that leetcode.nvim did not send.
---@param kind user.leetcode.panel.Kind
---@return user.leetcode.panel.Model
function M.not_started(kind)
  return {
    kind = kind,
    class = "error",
    verdict = "did not start",
    cases = {},
    notes = { "leetcode.nvim said why: see :messages." },
  }
end

local function is_continuation(byte) return byte ~= nil and byte >= 0x80 and byte < 0xC0 end

--- Where the lines `a` and `b` differ: for each the byte range ({ first, after }, counted from 0) between what
--- they have in common at the start and at the end, widened to whole characters; nil for both when they are
--- equal.
---@param a string
---@param b string
---@return integer[]? span_a
---@return integer[]? span_b
function M.diff_span(a, b)
  if a == b then return nil, nil end
  local shorter = math.min(#a, #b)
  local prefix = 0
  while prefix < shorter and a:byte(prefix + 1) == b:byte(prefix + 1) do
    prefix = prefix + 1
  end
  -- (the first differing byte continues a character: the character differs from its first byte on)
  while prefix > 0 and (is_continuation(a:byte(prefix + 1)) or is_continuation(b:byte(prefix + 1))) do
    prefix = prefix - 1
  end
  local suffix = 0
  while suffix < shorter - prefix and a:byte(#a - suffix) == b:byte(#b - suffix) do
    suffix = suffix + 1
  end
  -- (the common end starts inside a character: it starts at the next one)
  while suffix > 0 and is_continuation(a:byte(#a - suffix + 1)) do
    suffix = suffix - 1
  end
  return { prefix, #a - suffix }, { prefix, #b - suffix }
end

return M
