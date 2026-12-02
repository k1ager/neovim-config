-- The parts of the LeetCode testcase panel that need neither leetcode.nvim nor the configuration: the shape and
-- rules of testcases (lua/user/leetcode/panel/cases.lua), LeetCode's answers made into what the Test Result tab
-- shows (panel/result.lua), how that is drawn and the winbar (panel/render.lua), and the handling of text LeetCode
-- sent (lua/user/leetcode/untrusted.lua).
--   tests/run.sh leetcode_cases
-- prints "ok: N checks", or what failed and exits with 1. Run it after changing those files. The answers here are
-- built from leetcode.nvim's description of them (lua/leetcode/api/types.lua), not recorded from LeetCode.
local harness = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/harness.lua")
local ok = harness.ok

local repo = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(debug.getinfo(1, "S").source:sub(2)))))
vim.opt.rtp:prepend(repo)

local cases = require "user.leetcode.panel.cases"
local result = require "user.leetcode.panel.result"
local render = require "user.leetcode.panel.render"
local untrusted = require "user.leetcode.untrusted"

local function same(a, b) return vim.deep_equal(a, b) end
local function show(value) return vim.inspect(value) end

------------------------------------------------------------------------------------------------------- shape
local EXAMPLES = { "[2,7,11,15]\n9", "[3,2,4]\n6" }
local META =
  { name = "twoSum", params = { { name = "nums", type = "integer[]" }, { name = "target", type = "integer" } } }
local two_sum = cases.shape(EXAMPLES, META)
ok(
  "Two Sum: two lines a case, labelled nums and target",
  two_sum.lines == 2 and same(two_sum.labels, { "nums", "target" }),
  show(two_sum)
)
ok("its examples are cut into lines", same(two_sum.examples, { { "[2,7,11,15]", "9" }, { "[3,2,4]", "6" } }))
for name, meta in pairs {
  ["metadata that could not be decoded (an error's text)"] = "Expected value but found invalid token",
  ["no metadata"] = vim.NIL,
  ["metadata without parameters (a problem whose input is a text)"] = { manual = true },
  ["an empty parameter list"] = { params = {} },
} do
  local shape = cases.shape(EXAMPLES, meta)
  ok(name .. ": the number of lines is not known, and there are no labels", shape.lines == nil and shape.labels == nil)
  ok(name .. ": the examples are still there", #shape.examples == 2)
end
local three = cases.shape(EXAMPLES, { params = { { name = "a" }, { name = "b" }, { name = "c" } } })
ok(
  "parameters that disagree with the examples: the examples' lines, no labels",
  three.lines == 2 and three.labels == nil,
  show(three)
)
for name, bad in pairs {
  ["a space"] = "my nums",
  ["40 bytes"] = ("n"):rep(40),
  ["a %"] = "%{x}",
  ["a digit first"] = "1st",
  ["no text"] = 7,
} do
  local shape = cases.shape(EXAMPLES, { params = { { name = "nums" }, { name = bad } } })
  ok(("a parameter name with %s: no labels at all"):format(name), shape.lines == 2 and shape.labels == nil, show(shape))
end
local design = cases.shape({ '["LRUCache","put"]\n[[2],[1,1]]' }, { classname = "LRUCache", systemdesign = true })
ok(
  "a class: two lines, operations and arguments",
  design.lines == 2 and same(design.labels, { "operations", "arguments" }),
  show(design)
)
local uneven = cases.shape({ "[1]\n2", "[1]\n2\n3" }, META)
ok("examples that disagree: the number of lines is not known", uneven.lines == nil and uneven.labels == nil)
local none = cases.shape({}, META)
ok("no examples: the parameters give the lines", none.lines == 2 and same(none.labels, { "nums", "target" }))

---------------------------------------------------------------------------------------------------- validate
local function refused(list, shape, json)
  local valid, problem = cases.validate(list, shape, json)
  return valid == nil and problem or nil
end
local good = { { "[2,7,11,15]", "9" }, { "[3,2,4]", "6" } }
ok("the examples are valid", cases.validate(good, two_sum, true) == true)
ok("no case", same(refused({}, two_sum), { text = "A run needs at least one testcase." }))
local many = {}
for i = 1, 21 do
  many[i] = { "[1]", "2" }
end
ok("21 cases", same(refused(many, two_sum), { text = "At most 20 testcases." }), show(refused(many, two_sum)))
many[21] = nil
ok("20 cases are valid", cases.validate(many, two_sum, true) == true)
ok(
  "a case with a line too many: the first extra line",
  same(
    refused({ good[1], { "[3,2,4]", "6", "5" } }, two_sum),
    { case = 2, line = 3, text = "Case 2 has 3 lines; this problem takes 2." }
  ),
  show(refused({ good[1], { "[3,2,4]", "6", "5" } }, two_sum))
)
ok(
  "a case with a line too few: its last line",
  same(refused({ { "[3,2,4]" } }, two_sum), { case = 1, line = 1, text = "Case 1 has 1 line; this problem takes 2." }),
  show(refused({ { "[3,2,4]" } }, two_sum))
)
ok(
  "a blank line",
  same(refused({ { "[1]", "  " } }, two_sum), { case = 1, line = 2, text = "Case 1, line 2 is empty." })
)
local not_json =
  { case = 3, line = 1, json = true, text = "Case 3, line 1 is not a JSON value (check brackets, commas and quotes)." }
ok(
  "a line that is no JSON value",
  same(refused({ good[1], good[2], { "[1,2", "3" } }, two_sum, true), not_json),
  show(refused({ good[1], good[2], { "[1,2", "3" } }, two_sum, true))
)
ok("which is only checked when asked", cases.validate({ { "[1,2", "3" } }, two_sum) == true)
for _, value in ipairs { "9", "-1.5", '"a\\"b"', "true", "null", "[[1,null],[2]]", '{"a":1}' } do
  ok(("%s is a JSON value"):format(value), cases.validate({ { value, "1" } }, two_sum, true) == true)
end
local odd = cases.shape({ "abc def\n9" }, META)
ok(
  "an example's line that is no JSON is valid, in any case",
  cases.validate({ { "[1]", "2" }, { "abc def", "9" } }, odd, true) == true
)
ok("another such line is not", refused({ { "abc xyz", "9" } }, odd, true) ~= nil)
local big = { { "[" .. ("1,"):rep(524288) .. "1]", "2" } }
ok(
  "more than 1 MiB",
  same(refused(big, two_sum, true), { text = "The testcases are larger than 1 MiB." }),
  show(refused(big, two_sum, true))
)
local free = cases.shape({ "a line\nanother\na third" }, { manual = true })
ok(
  "without a known number of lines only the counts and the size are checked",
  cases.validate({ { "any text", "[1,2", "x" } }, free, true) == true and refused({}, free, true) ~= nil
)

---------------------------------------------------------------------------------- the text sent, and the source
ok("the text sent is every line in order", cases.serialise(good) == "[2,7,11,15]\n9\n[3,2,4]\n6")
local source, first_rows = cases.source(good)
ok(
  "the raw form has an empty line between cases",
  same(source, { "[2,7,11,15]", "9", "", "[3,2,4]", "6" }) and same(first_rows, { 1, 4 }),
  show { source, first_rows }
)
ok("and parses back", same(cases.parse_source(source, two_sum), good))
ok(
  "blank lines anywhere are only for the eye",
  same(cases.parse_source({ "", "[2,7,11,15]", "", " ", "9", "[3,2,4]", "6", "", "" }, two_sum), good)
)
local parsed, problem = cases.parse_source({ "[1]", "2", "[3]" }, two_sum)
ok(
  "a count that is no multiple",
  parsed == nil and same(problem, { text = "The source has 3 lines; this problem takes 2 per case." }),
  show { parsed, problem }
)
ok("an empty source has no case", same(cases.parse_source({ "", " " }, two_sum), {}))
ok(
  "without a known number of lines the source is one case",
  same(cases.parse_source({ "a", "", "b" }, free), { { "a", "b" } }) and same(cases.parse_source({ "" }, free), {})
)
for row, case in pairs { [1] = 1, [2] = 1, [3] = 2, [4] = 2, [5] = 2, [9] = 2 } do
  ok(
    ("row %d of the raw form is in case %d"):format(row, case),
    cases.source_case_at(source, row, two_sum) == case,
    cases.source_case_at(source, row, two_sum)
  )
end
ok("an empty raw form is case 1", cases.source_case_at({ "" }, 1, two_sum) == 1)
ok("without a known number of lines every row is case 1", cases.source_case_at({ "a", "b" }, 2, free) == 1)
ok("two lines fit Two Sum", cases.fits({ "[1]", "2" }, two_sum) and not cases.fits({ "[1]" }, two_sum))
ok("anything fits a shape without a known number of lines", cases.fits({ "a" }, free))

---------------------------------------------------------------------------------------------- untrusted text
local INVISIBLE = {
  0x200B,
  0x200C,
  0x200D,
  0x200E,
  0x200F,
  0x202A,
  0x202B,
  0x202C,
  0x202D,
  0x202E,
  0x2060,
  0x2066,
  0x2067,
  0x2068,
  0x2069,
  0xFEFF,
}
for _, code in ipairs(INVISIBLE) do
  local char = vim.fn.nr2char(code)
  local spelled = ("<U+%04X>"):format(code)
  ok(
    ("%s is spelled out"):format(spelled),
    untrusted.show_invisible("a" .. char .. "b" .. char) == "a" .. spelled .. "b" .. spelled,
    untrusted.show_invisible("a" .. char .. "b" .. char)
  )
end
ok(
  "other text is left as it is",
  untrusted.show_invisible "caf\195\169 \226\128\147 \239\188\129" == "caf\195\169 \226\128\147 \239\188\129"
)
local long = untrusted.lines(("x"):rep(70 * 1024), result.FIELD_MAX_BYTES, result.FIELD_MAX_LINES)
ok(
  "70 KiB are cut to 64, and the cut is told",
  #long == 2 and #long[1] == 64 * 1024 and long[2] == "... (6144 more bytes not shown)",
  show { #long, long[2] }
)
local tall = untrusted.lines(("y\n"):rep(3000), result.FIELD_MAX_BYTES, result.FIELD_MAX_LINES)
ok(
  "3000 lines are cut to 2000, and the cut is told",
  #tall == 2001 and tall[2000] == "y" and tall[2001]:match "^%.%.%. %(%d+ more bytes not shown%)$" ~= nil,
  show { #tall, tall[2001] }
)
local kept, dropped = untrusted.cut("ab\195\169", 3)
ok("a cut does not split a character", kept == "ab" and dropped == 2, show { kept, dropped })
ok("a text that fits is not cut", same({ untrusted.cut("ab\195\169", 4) }, { "ab\195\169", 0 }))
ok("a newline at the end makes no line", same(untrusted.lines("a\nb\n", 100, 100), { "a", "b" }))
ok("control characters stay bytes of the line", same(untrusted.lines("a\0b\27[31m", 100, 100), { "a\0b\27[31m" }))
ok(
  "one line of a text",
  untrusted.one_line("first\nsecond", 100) == "first" and untrusted.one_line("abcdef", 3) == "abc"
)

----------------------------------------------------------------------------------------------- differences
local function spans(a, b) return { result.diff_span(a, b) } end
ok("equal lines do not differ", same(spans("[0,1]", "[0,1]"), {}))
ok("the differing middle", same(spans("[0,2]", "[1,2]"), { { 1, 2 }, { 1, 2 } }), show(spans("[0,2]", "[1,2]")))
ok("an insertion", same(spans("[1,2]", "[1,5,2]"), { { 3, 3 }, { 3, 5 } }), show(spans("[1,2]", "[1,5,2]")))
ok(
  "characters that share their first byte differ as whole characters",
  same(spans("x\195\169y", "x\195\168y"), { { 1, 3 }, { 1, 3 } }),
  show(spans("x\195\169y", "x\195\168y"))
)
ok("against an empty line", same(spans("abc", ""), { { 0, 3 }, { 0, 0 } }))
ok("nothing in common", same(spans("abc", "xyz"), { { 0, 3 }, { 0, 3 } }))

-------------------------------------------------------------------------------------------------- verdicts
local RUN = { kind = "run", cases = good, shape = two_sum }
local SUBMISSION = { kind = "submission", cases = {}, shape = two_sum }
local function run_answer(fields)
  return vim.tbl_extend("force", {
    status_code = 10,
    status_runtime = "0 ms",
    code_answer = { "[0,1]", "[1,2]" },
    expected_code_answer = { "[0,1]", "[1,2]" },
    std_output_list = { "", "" },
    compare_result = "11",
    total_testcases = 2,
    submission_id = "runcode_1",
  }, fields or {})
end

local model = result.from_response(run_answer(), RUN)
ok(
  "a run with every case passing is Accepted",
  model.kind == "run" and model.class == "accepted" and model.verdict == "Accepted" and model.runtime == "0 ms",
  show(model)
)
ok("with its cases: the input sent, the output and what was expected", #model.cases == 2 and same(model.cases[2], {
  input = { "[3,2,4]", "6" },
  labelled = true,
  output = { "[1,2]" },
  expected = { "[1,2]" },
  pass = true,
}) and model.first_failed == nil, show(model.cases))
model = result.from_response(
  run_answer { compare_result = "10", code_answer = { "[0,1]", "[0,2]" }, std_output_list = { "", "seen 3\n" } },
  RUN
)
ok(
  "a run with a failing case is Wrong Answer, and the first failed case is noted",
  model.class == "failed" and model.verdict == "Wrong Answer" and model.first_failed == 2,
  show(model)
)
ok(
  "a failing case has what it printed",
  model.cases[2].pass == false and same(model.cases[2].stdout, { "seen 3" }) and model.cases[1].stdout == nil,
  show(model.cases)
)
model = result.from_response(run_answer { compare_result = vim.NIL }, RUN)
ok(
  "a run without LeetCode's comparison marks no case, and is no Accepted",
  model.class == "failed" and model.cases[1].pass == nil and model.first_failed == nil,
  show(model)
)
model = result.from_response(run_answer { code_answer = { "[0,1]", "[1,2]", "" }, compare_result = "111" }, RUN)
ok("answers beyond the cases sent are not shown", #model.cases == 2, #model.cases)
model = result.from_response(run_answer { code_answer = { "[0,1]" } }, RUN)
ok("a case without an answer has no output", #model.cases == 2 and model.cases[2].output == nil, show(model.cases))
model = result.from_response(run_answer(), { kind = "run", cases = { { "a", "b", "c" } }, shape = free })
ok(
  "without a known number of lines the cases are those LeetCode counted, without an input",
  #model.cases == 2 and model.cases[1].input == nil and same(model.cases[1].output, { "[0,1]" }),
  show(model.cases)
)

local function submitted(fields)
  return vim.tbl_extend("force", {
    status_code = 10,
    status_runtime = "0 ms",
    status_memory = "17.9 MB",
    total_correct = 57,
    total_testcases = 57,
    runtime_percentile = 100,
    memory_percentile = 85.1234,
    submission_id = "1234",
  }, fields or {})
end
model = result.from_response(submitted(), SUBMISSION)
ok(
  "an accepted submission: the count, runtime and memory, and what they beat",
  model.class == "accepted"
    and model.verdict == "Accepted"
    and model.passed == 57
    and model.total == 57
    and model.runtime == "0 ms"
    and model.memory == "17.9 MB"
    and model.runtime_beats == 100
    and model.memory_beats == 85.1234,
  show(model)
)
model = result.from_response(submitted { runtime_percentile = vim.NIL, memory_percentile = vim.NIL }, SUBMISSION)
ok(
  "an accepted submission without percentiles has none",
  model.class == "accepted" and model.runtime_beats == nil and model.memory_beats == nil
)
local WRONG = submitted {
  status_code = 11,
  status_msg = "Wrong Answer",
  total_correct = 38,
  last_testcase = "[3,3]\n6",
  code_output = "[0,0]",
  expected_output = "[0,1]",
  std_output = "",
}
model = result.from_response(WRONG, SUBMISSION)
ok(
  "a wrong submission: the count and the case it ended at",
  model.class == "failed"
    and model.verdict == "Wrong Answer"
    and model.passed == 38
    and same(model.last, {
      input = { "[3,3]", "6" },
      labelled = true,
      output = { "[0,0]" },
      expected = { "[0,1]" },
      pass = false,
    })
    and same(model.last_input, { "[3,3]", "6" }),
  show(model)
)
model = result.from_response(
  submitted { status_code = 11, last_testcase = "[1]\n2\n3", code_output = { "a", "b" } },
  SUBMISSION
)
ok(
  "a last input of another number of lines takes no labels; an output in pieces is joined",
  model.last.labelled == false and same(model.last.output, { "a", "b" }),
  show(model.last)
)
for code, words in pairs { [12] = "Memory Limit Exceeded", [13] = "Output Limit Exceeded", [14] = "Time Limit Exceeded" } do
  model =
    result.from_response(submitted { status_code = code, status_msg = words, last_testcase = "[1]\n2" }, SUBMISSION)
  ok(
    ("status %d of a submission is a limit, in LeetCode's words, with the last input"):format(code),
    model.class == "limit" and model.verdict == words and same(model.last_input, { "[1]", "2" }),
    show(model)
  )
  model =
    result.from_response(run_answer { status_code = code, status_msg = words, std_output_list = { "a\n", "b\n" } }, RUN)
  ok(
    ("status %d of a run: no cases, and what was printed last"):format(code),
    model.class == "limit" and #model.cases == 0 and same(model.stdout, { "b" }),
    show(model)
  )
end
model = result.from_response(
  run_answer {
    status_code = 15,
    status_msg = "Runtime Error",
    full_runtime_error = "ZeroDivisionError: division by zero\n    x = 1 / 0\n",
    std_output_list = { "one\n", "two\n" },
  },
  RUN
)
ok(
  "a runtime error of a run: the error and what was printed last",
  model.class == "error"
    and model.verdict == "Runtime Error"
    and same(model.error_lines, { "ZeroDivisionError: division by zero", "    x = 1 / 0" })
    and same(model.stdout, { "two" })
    and #model.cases == 0,
  show(model)
)
model = result.from_response(
  submitted { status_code = 15, status_msg = "Runtime Error", full_runtime_error = "boom", last_testcase = "[1]\n2" },
  SUBMISSION
)
ok(
  "a runtime error of a submission: the error and the last input",
  model.class == "error" and same(model.error_lines, { "boom" }) and same(model.last_input, { "[1]", "2" }),
  show(model)
)
model =
  result.from_response(run_answer { status_code = 15, status_msg = "Invalid Testcase", invalid_testcase = true }, RUN)
ok("an invalid testcase is told in leetcode.nvim's words", model.verdict == "Invalid Testcase", model.verdict)
model = result.from_response(run_answer { status_code = 16, status_msg = "Internal Error" }, RUN)
ok("an internal error", model.class == "error" and model.verdict == "Internal Error" and #model.notes == 0, show(model))
model = result.from_response(run_answer { status_code = 20, full_compile_error = "Line 3: SyntaxError\n" }, RUN)
ok(
  "a compile error",
  model.class == "error" and model.verdict == "Compile Error" and same(model.error_lines, { "Line 3: SyntaxError" }),
  show(model)
)
model = result.from_response(run_answer { status_code = 99 }, RUN)
ok("an unknown status", model.class == "unknown" and model.verdict == "Unknown result (status 99)", show(model))
for name, code in pairs { ["a text"] = "10", ["a fraction"] = 10.5, ["a list"] = { 10 }, ["null"] = vim.NIL } do
  model = result.from_response(run_answer { status_code = code }, RUN)
  ok(
    ("a status that is %s is unknown, and is not shown"):format(name),
    model.class == "unknown" and model.verdict == "Unknown result",
    show(model)
  )
end
model = result.from_response(
  run_answer {
    status_runtime = { "0 ms" },
    code_answer = "[0,1]",
    expected_code_answer = { "[0,1]", 7 },
    std_output_list = 3,
    compare_result = { "11" },
    total_testcases = "2",
  },
  RUN
)
ok(
  "fields of the wrong type count as absent",
  model.runtime == nil
    and #model.cases == 2
    and model.cases[1].output == nil
    and model.cases[1].expected == nil
    and model.cases[1].pass == nil,
  show(model)
)
model = result.from_response(
  submitted { status_code = 11, last_testcase = 5, code_output = 5, total_correct = "x", status_memory = {} },
  SUBMISSION
)
ok(
  "also in a submission",
  model.last == nil and model.last_input == nil and model.passed == nil and model.memory == nil,
  show(model)
)

local waiting = result.waiting("run", "judging")
ok("while waiting", waiting.class == "waiting" and waiting.verdict == "judging..." and #waiting.cases == 0)
local failed = result.failure("submission", "Could not reach LeetCode.")
ok(
  "a failure before a verdict",
  failed.kind == "submission" and failed.verdict == "failed" and same(failed.notes, { "Could not reach LeetCode." })
)
ok("a run that did not start", result.not_started("run").verdict == "did not start")

--------------------------------------------------------------------------------------------------- drawing
local HINT = "the keys"
local function drawn(drawn_model, index, labels)
  local lines, marks = render.result(drawn_model, index or 1, labels, HINT)
  return lines, marks
end
--- The group of the mark of `lines` that covers `piece` on the first line holding it; `over` for a mark drawn over.
local function group_at(lines, marks, piece, over)
  for row, line in ipairs(lines) do
    local col = line:find(piece, 1, true)
    if col then
      for _, mark in ipairs(marks) do
        local last = mark.end_col == -1 and #line or mark.end_col
        if
          mark.row == row - 1
          and mark.col <= col - 1
          and col - 1 + #piece <= last
          and (mark.over or false) == (over or false)
        then
          return mark.group
        end
      end
      return nil
    end
  end
end

model = result.from_response(
  run_answer { compare_result = "10", code_answer = { "[0,1]", "[0,2]" }, std_output_list = { "", "seen 3\n" } },
  RUN
)
local lines, marks = drawn(model, 2, two_sum.labels)
ok(
  "a wrong answer, drawn",
  same(lines, {
    "Run: Wrong Answer    Runtime: 0 ms",
    "Input",
    "  nums =   [3,2,4]",
    "  target = 6",
    "Stdout",
    "  seen 3",
    "Output",
    "  [0,2]",
    "Expected",
    "  [1,2]",
    "",
    HINT,
  }),
  table.concat(lines, "\n")
)
ok("the verdict is in the failure's colour", group_at(lines, marks, "Wrong Answer") == "LeetPanelFailed")
ok("the headings are headings", group_at(lines, marks, "Expected") == "LeetPanelHeading")
ok("a label is a label", group_at(lines, marks, "target = ") == "LeetPanelLabel")
ok("a value is on its box", group_at(lines, marks, "[3,2,4]") == "LeetPanelValue")
ok("the hint is a hint", group_at(lines, marks, HINT) == "LeetPanelHint")
local out_marks = vim.tbl_filter(function(mark) return mark.over end, marks)
ok(
  "the differing part of the output and of what was expected is marked",
  same(out_marks, {
    { row = 7, col = 3, end_col = 4, group = "LeetPanelDiffOut", over = true },
    { row = 9, col = 3, end_col = 4, group = "LeetPanelDiffExp", over = true },
  }),
  show(out_marks)
)
lines, marks = drawn(result.from_response(run_answer { code_answer = { "[1,0]", "[1,2]" } }, RUN), 1, two_sum.labels)
ok(
  "a passing case whose output differs from what was expected has no difference marked",
  #vim.tbl_filter(function(mark) return mark.over end, marks) == 0 and lines[1] == "Run: Accepted    Runtime: 0 ms",
  table.concat(lines, "\n")
)
ok("Accepted is in the accepted colour", group_at(lines, marks, "Accepted") == "LeetPanelAccepted")
lines = drawn(result.from_response(run_answer(), RUN), 1, nil)
ok("without labels the input's lines stand alone", lines[3] == "  [2,7,11,15]" and lines[4] == "  9", lines[3])
lines = drawn(result.from_response(submitted(), SUBMISSION))
ok(
  "an accepted submission, drawn",
  same(lines, {
    "Submission: Accepted",
    "57 / 57 testcases passed",
    "Runtime   0 ms   Beats 100.00%",
    "Memory    17.9 MB   Beats 85.12%",
    "",
    HINT,
  }),
  table.concat(lines, "\n")
)
lines = drawn(result.from_response(submitted { runtime_percentile = vim.NIL, memory_percentile = vim.NIL }, SUBMISSION))
ok("without percentiles nothing is beaten", lines[3] == "Runtime   0 ms" and lines[4] == "Memory    17.9 MB", lines[3])
lines, marks = drawn(result.from_response(WRONG, SUBMISSION), 1, two_sum.labels)
ok(
  "a wrong submission, drawn",
  same(lines, {
    "Submission: Wrong Answer    38 / 57 testcases passed",
    "Last executed input",
    "  nums =   [3,3]",
    "  target = 6",
    "Output",
    "  [0,0]",
    "Expected",
    "  [0,1]",
    "",
    HINT,
  }),
  table.concat(lines, "\n")
)
ok(
  "with its difference marked",
  same(vim.tbl_filter(function(mark) return mark.over end, marks), {
    { row = 5, col = 5, end_col = 6, group = "LeetPanelDiffOut", over = true },
    { row = 7, col = 5, end_col = 6, group = "LeetPanelDiffExp", over = true },
  }),
  show(marks)
)
lines, marks =
  drawn(result.from_response(run_answer { status_code = 20, full_compile_error = "Line 3: SyntaxError" }, RUN))
ok(
  "a compile error, drawn",
  same(lines, { "Run: Compile Error    Runtime: 0 ms", "  Line 3: SyntaxError", "", HINT })
    and group_at(lines, marks, "Line 3") == "LeetPanelProblem",
  table.concat(lines, "\n")
)
lines, marks = drawn(waiting)
ok(
  "waiting, drawn",
  same(lines, { "Run: judging...", "", HINT }) and group_at(lines, marks, "judging...") == "LeetPanelWaiting",
  table.concat(lines, "\n")
)
lines = drawn(failed)
ok("a failure, drawn", same(lines, { "Submission: failed", "Could not reach LeetCode.", "", HINT }))
ok("the label of a value is padded to the longest", render.label({ "nums", "target" }, 1) == "nums =   ")

---------------------------------------------------------------------------------------------------- winbar
local function winbar(view)
  return render.winbar(
    vim.tbl_extend("force", { tab = "testcase", count = 2, selected = 1, source = false, width = 80 }, view)
  )
end
ok(
  "the Testcase tab's winbar",
  winbar {}
    == "%#LeetPanelTabSel# Testcase %#LeetPanelTab# Test Result %*   %#LeetPanelCaseSel# Case 1 %* %#LeetPanelCase# Case 2 %*",
  winbar {}
)
ok(
  "the Test Result tab's, with marks",
  winbar { tab = "result", selected = 2, marks = { true, false } }
    == "%#LeetPanelTab# Testcase %#LeetPanelTabSel# Test Result %*   %#LeetPanelCaseOk# \226\156\147 Case 1 %* %#LeetPanelCaseErrSel# \226\156\151 Case 2 %*",
  winbar { tab = "result", selected = 2, marks = { true, false } }
)
ok(
  "without cases",
  winbar { tab = "result", count = 0 } == "%#LeetPanelTab# Testcase %#LeetPanelTabSel# Test Result %*",
  winbar { tab = "result", count = 0 }
)
ok(
  "the raw form",
  winbar { source = true }
    == "%#LeetPanelTabSel# Testcase %#LeetPanelTab# Test Result %*   %#LeetPanelCaseSel# Source %*",
  winbar { source = true }
)
--- The text a winbar shows, without its highlight items.
local function text_of(bar) return (bar:gsub("%%#[%w_]+#", ""):gsub("%%%*", "")) end
local narrow = winbar { count = 20, selected = 10, width = 60 }
ok(
  "twenty cases in a narrow window: the cases around the selected one",
  text_of(narrow) == " Testcase  Test Result     \226\128\166  Case 10   Case 11  \226\128\166 ",
  text_of(narrow)
)
ok("which fit the window", vim.api.nvim_strwidth(text_of(narrow)) <= 60, vim.api.nvim_strwidth(text_of(narrow)))
ok(
  "at the first case only what follows is left out",
  text_of(winbar { count = 20, selected = 1, width = 60 })
    == " Testcase  Test Result     Case 1   Case 2   Case 3  \226\128\166 ",
  text_of(winbar { count = 20, selected = 1, width = 60 })
)
ok(
  "a wide window shows every case",
  not text_of(winbar { count = 20, selected = 10, width = 400 }):find "\226\128\166"
    and text_of(winbar { count = 20, selected = 10, width = 400 }):find(" Case 20 ", 1, true) ~= nil
)
for _, bar in ipairs { winbar {}, narrow, winbar { tab = "result", marks = { false, true } }, winbar { source = true } } do
  ok("a winbar has no % but its highlight items: " .. text_of(bar), not text_of(bar):find("%", 1, true))
end

harness.report()
