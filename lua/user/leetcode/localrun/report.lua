-- What the Test Result tab shows of a local run, as data: the records driver.py wrote made into the panel's model
-- (lua/user/leetcode/panel/result.lua has its form). The solution can write to the same file, so a record of
-- another form counts as absent. Pure Lua: it loads in a Neovim without the configuration.
local result = require "user.leetcode.panel.result"
local untrusted = require "user.leetcode.untrusted"

local M = {}

local VERDICT = "not LeetCode's verdict"
-- How much is shown of what the driver itself printed as it died, and of a line of the solution.
local STDERR_MAX_BYTES, STDERR_MAX_LINES, SOURCE_MAX_BYTES = 4096, 20, 200
-- (driver.py sends fewer)
local MAX_FRAMES = 10

---@class user.leetcode.localrun.End how the driver's process ended
---@field stopped "user"|"time"|"output"? why it was killed, when it was
---@field unread boolean? the results are longer than what was read of them
---@field code integer
---@field signal integer
---@field stderr string what it printed besides the cases' own prints

---@class user.leetcode.localrun.Run what is known of a run besides the records
---@field job user.leetcode.localrun.Job
---@field labelled boolean the inputs' lines are the panel's shape's
---@field many_answers boolean the description takes more than one answer
---@field run_key string the key of a run at LeetCode
---@field ended user.leetcode.localrun.End

--- The records in the text `written` of the results file. A last line that was cut off, or anything else that is
--- no record, is left out.
---@param written string
---@return table[]
function M.records(written)
  local records = {}
  for line in vim.gsplit(written, "\n", { plain = true }) do
    local decoded, record = pcall(vim.json.decode, line, { luanil = { object = true } })
    if decoded and type(record) == "table" and type(record.event) == "string" then records[#records + 1] = record end
  end
  return records
end

local function text(value) return type(value) == "string" and value or "" end

-- `value` when it is a whole number from `least` on that a count or a line can be, else nil.
local function whole(value, least)
  local is_whole = type(value) == "number" and value % 1 == 0 and value >= least and value < 2 ^ 31
  return is_whole and value or nil
end

local function shown(value) return untrusted.lines(text(value), result.FIELD_MAX_BYTES, result.FIELD_MAX_LINES) end

local function frame(line, words) return { line = line, text = untrusted.one_line(words, SOURCE_MAX_BYTES) } end

-- The frames of `failure`, with a remark where the driver left some out.
local function frames_of(failure)
  local frames = {}
  for _, item in ipairs(type(failure.frames) == "table" and failure.frames or {}) do
    if #frames == MAX_FRAMES then break end
    if type(item) == "table" and whole(item[1], 1) then
      frames[#frames + 1] = frame(item[1], ("%s: %s"):format(text(item[2]), text(item[3])))
    end
  end
  if whole(failure.skipped, 1) then
    table.insert(frames, #frames / 2 + 1, { text = ("... (%d more calls)"):format(failure.skipped) })
  end
  return frames
end

-- What a case's comparison means: the words of its status and of the summary, and whether the case passed.
local COMPARED = {
  same = { "same as expected", "same as expected", true },
  same_within = { "same as expected, within 1e-5", "same as expected", true },
  same_any_order = { "same as expected, in another order", "same as expected", true },
  differs = { "differs from the expected output", "differs", false },
  unknown = { "the expected output cannot be compared", "not compared", nil },
}
local NO_EXPECTED = { "ran, with no expected output to compare", "not compared", nil }
local FAILED = {
  error = { "error", "with an error", false },
  time_limit = { "stopped", "over the time limit", false },
  bad_input = { "the input cannot be read", "with an input that cannot be read", false },
}
local UNFINISHED = { "did not finish", "not finished", false }
local NO_RESULT = { "no result", "without a result", nil }

-- The block of `case`, whose record is `record` (nil when it has none, for the reason `missing`), and its word in the
-- summary.
local function block_of(case, record, missing, run)
  local failure = record and record.status ~= "ok" and type(record.error) == "table" and record.error or nil
  local meaning
  if not record then
    meaning = missing
  elseif failure then
    meaning = FAILED[record.status] or FAILED.error
  else
    meaning = COMPARED[record.compare] or NO_EXPECTED
  end
  ---@type user.leetcode.panel.Block
  local block = {
    status = ("Case %d: %s"):format(case.index, meaning[1]),
    pass = meaning[3],
    notes = {},
    input = vim.tbl_map(untrusted.show_invisible, case.lines),
    labelled = run.labelled,
  }
  local function note(words) block.notes[#block.notes + 1] = words end
  if case.expected then
    block.expected, block.expected_source = shown(case.expected), case.expected_source
  end
  if not record then return block, meaning[2] end

  if type(record.ms) == "number" then block.status = ("%s    %.2f ms"):format(block.status, record.ms) end
  if failure then
    block.error_lines, block.frames = shown(failure.message), frames_of(failure)
    if failure.type == "NameError" then
      note "LeetCode may predefine this name: a local run has the names of prelude.py only."
    end
  else
    block.output = shown(record.output)
    if whole(record.output_bytes, #text(record.output) + 1) then
      note(("The output has %d bytes, of which the first are shown."):format(record.output_bytes))
    end
  end
  if meaning == NO_EXPECTED then note(("A run at LeetCode (%s) tells the expected output."):format(run.run_key)) end
  if meaning == COMPARED.differs and run.many_answers then
    block.pass = nil
    note "The description takes more than one answer: LeetCode may accept this one."
  end
  -- (an output that is a list of lists)
  if meaning == COMPARED.differs and run.job.any_order and vim.startswith(text(record.output), "[[") then
    note "Only the order of the outer list was disregarded: LeetCode may disregard the order inside its lists too."
  end
  if text(record.printed) ~= "" then block.stdout = shown(record.printed) end
  if record.printed_cut == true then note "More was printed than is shown." end
  return block, meaning[2]
end

-- "3 cases: 1 same as expected, 2 differ".
local function summary_of(words)
  local order, counts = {}, {}
  for _, word in ipairs(words) do
    if not counts[word] then order[#order + 1] = word end
    counts[word] = (counts[word] or 0) + 1
  end
  local parts = vim.tbl_map(function(word) return ("%d %s"):format(counts[word], word) end, order)
  return ("%d case%s: %s"):format(#words, #words == 1 and "" or "s", table.concat(parts, ", "))
end

local STOPPED = {
  user = "Stopped by you.",
  time = "Stopped: the run took too long as a whole.",
  output = "Stopped: too much was printed past the capture of a case's prints.",
}

local UNREAD = "The results are too long to be read as a whole: the last cases are missing."

local function model_of(notes) return { kind = "local", class = "local", verdict = VERDICT, cases = {}, notes = notes } end

--- The model while `count` cases run; `stop_key` stops them.
---@param count integer
---@param stop_key string
---@return user.leetcode.panel.Model
function M.running(count, stop_key)
  return model_of { ("Running %d case%s... %s stops it."):format(count, count == 1 and "" or "s", stop_key) }
end

--- The model of a run that has ended, from the driver's `records`, and a summary of fixed words and numbers.
---@param records table[]
---@param run user.leetcode.localrun.Run
---@return user.leetcode.panel.Model model
---@return string summary
function M.model(records, run)
  local by_index, started, refused, ended = {}, nil, nil, false
  for _, record in ipairs(records) do
    if record.event == "case" and whole(record.index, 1) then by_index[record.index] = record end
    if record.event == "start" then started = record end
    if record.event == "refused" then refused = record end
    if record.event == "end" then ended = true end
  end

  local job = run.job
  if refused then
    local model = model_of { "Nothing was run:" }
    model.error_lines = shown(refused.reason)
    if whole(refused.line, 1) then
      model.frames = { frame(refused.line, vim.trim(job.code[refused.line - job.first_line + 1] or "")) }
    end
    return model, "nothing was run"
  end

  local model, words = model_of {}, {}
  -- (the first case without a record is the one the run ended in)
  local missing = started and not run.ended.unread and UNFINISHED or NO_RESULT
  for i, case in ipairs(job.cases) do
    local record = by_index[case.index]
    model.cases[i], words[i] = block_of(case, record, missing, run)
    if not record then missing = NO_RESULT end
    if model.cases[i].pass == false and not model.first_failed then model.first_failed = i end
  end
  local summary = summary_of(words)
  model.notes[1] = summary
  if started and text(started.python) ~= "" then
    model.notes[2] = ("Python %s of this machine: LeetCode's can differ."):format(
      untrusted.one_line(started.python, 20)
    )
  end
  if not ended then
    local how = run.ended
    local why = how.stopped and STOPPED[how.stopped] or (how.unread and UNREAD)
    if not why then
      why = how.signal ~= 0 and ("The run was ended by signal %d."):format(how.signal)
        or ("The run ended early, with exit code %d."):format(how.code)
      if how.stderr ~= "" then model.error_lines = untrusted.lines(how.stderr, STDERR_MAX_BYTES, STDERR_MAX_LINES) end
    end
    table.insert(model.notes, 1, why)
  end
  return model, summary
end

return M
