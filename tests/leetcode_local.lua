-- The parts of LeetCode's local runs that need neither leetcode.nvim nor the configuration
-- (lua/user/leetcode/localrun/): the problem's shape and the request (request.lua), where expected outputs come from
-- (expected.lua), the driver with the real python3 (driver.py), and its records made into what the Test Result tab
-- shows (report.lua).
--   tests/run.sh leetcode_local
-- prints "ok: N checks", or what failed and exits with 1. The metadata and descriptions here have the forms LeetCode
-- sends; none was recorded from an account.
local harness = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/harness.lua")
local ok = harness.ok

local repo = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(debug.getinfo(1, "S").source:sub(2)))))
vim.opt.rtp:prepend(repo)

local expected = require "user.leetcode.localrun.expected"
local render = require "user.leetcode.panel.render"
local report = require "user.leetcode.localrun.report"
local request = require "user.leetcode.localrun.request"
local result = require "user.leetcode.panel.result"

local function same(a, b) return vim.deep_equal(a, b) end
local function show(value) return vim.inspect(value) end
local function has(text, piece) return text:find(piece, 1, true) ~= nil end

local scratch = assert(vim.uv.fs_mkdtemp(vim.fs.joinpath(vim.uv.os_tmpdir(), "leetcode_local.XXXXXX")))

-- { "nums", "integer[]", "target", "integer" } as LeetCode describes parameters.
local function params(pairs_of)
  local list = {}
  for i = 1, #pairs_of, 2 do
    list[#list + 1] = { name = pairs_of[i], type = pairs_of[i + 1] }
  end
  return list
end
local function a_function(name, takes, returns, more)
  return vim.tbl_extend("force", { name = name, params = params(takes), ["return"] = { type = returns } }, more or {})
end
local TWO_SUM = a_function("twoSum", { "nums", "integer[]", "target", "integer" }, "integer[]")
local LRU = {
  classname = "LRUCache",
  constructor = { params = params { "capacity", "integer" } },
  methods = {
    { name = "get", params = params { "key", "integer" }, ["return"] = { type = "integer" } },
    { name = "put", params = params { "key", "integer", "value", "integer" }, ["return"] = { type = "void" } },
  },
  systemdesign = true,
}

----------------------------------------------------------------------------------------------------- request
local function refused(name, meta, why)
  local spec, refusal = request.spec_of(meta)
  ok(name .. ": refused", spec == nil and refusal == why, show { spec, refusal })
end
do
  local spec = assert(request.spec_of(TWO_SUM))
  ok("Two Sum's shape", spec.kind == "function" and spec.name == "twoSum" and #spec.params == 2, show(spec))
  ok("a function's case has a line per parameter", request.case_lines(spec) == 2)
  spec = assert(request.spec_of(LRU))
  ok("a class's shape", spec.kind == "class" and spec.class == "LRUCache" and #spec.methods == 2, show(spec))
  ok("a class's case has two lines", request.case_lines(spec) == 2)

  local decoded =
    vim.json.decode '{"name":"f","params":[{"name":"a","type":"integer"}],"return":{"type":"integer"},"output":null}'
  ok(
    "an output that is null in the JSON is none",
    (request.spec_of(decoded) or {}).output == nil and request.spec_of(decoded) ~= nil
  )
  local in_place = a_function("f", { "a", "integer[]" }, "void", { output = { paramindex = 0 } })
  ok("a function that changes its parameter", same(request.spec_of(in_place).output, { param = 0 }))

  refused("metadata that could not be decoded", "Expected value", request.NO_METADATA)
  refused("no metadata", vim.NIL, request.NO_METADATA)
  refused(
    "a problem with a driver of LeetCode's own",
    vim.tbl_extend("force", TWO_SUM, { manual = true }),
    request.MANUAL
  )
  refused("a void function without an output", a_function("f", { "a", "integer[]" }, "void"), request.JUDGED)
  refused(
    "an output parameter it does not have",
    a_function("f", { "a", "integer[]" }, "void", { output = { paramindex = 1 } }),
    request.JUDGED
  )
  refused(
    "an output of a size that is not known",
    a_function("f", { "a", "integer[]" }, "integer", { output = { paramindex = 0, size = "sizes" } }),
    request.JUDGED
  )
  refused("no parameters", a_function("f", {}, "integer"), request.UNKNOWN_SHAPE)
  for name, bad in pairs { dunder = "__class__", call = "f()", space = "a b", empty = "", long = ("a"):rep(65) } do
    refused("a function's name: " .. name, a_function(bad, { "a", "integer" }, "integer"), request.UNKNOWN_SHAPE)
    refused("a parameter's name: " .. name, a_function("f", { bad, "integer" }, "integer"), request.UNKNOWN_SHAPE)
    local class = vim.deepcopy(LRU)
    class.methods[1].name = bad
    refused("a method's name: " .. name, class, request.UNKNOWN_SHAPE)
  end
  refused("a type with code in it", a_function("f", { "a", "integer;import os" }, "integer"), request.UNKNOWN_SHAPE)

  local path = vim.fs.joinpath(scratch, "request.json")
  request.write(path, { a = 1 })
  ok("only the user can read the request", vim.uv.fs_stat(path).mode % 512 == tonumber("600", 8))
  ok("a request does not replace a file", not pcall(request.write, path, { a = 2 }))
end

---------------------------------------------------------------------------------------------------- expected
local PRE = "<p>x</p>\n<pre>\n<strong>Input:</strong> nums = [2,7,11,15], target = 9\n<strong>Output:</strong> [0,1]\n"
  .. "<strong>Explanation:</strong> Because nums[0] + nums[1] == 9.\n</pre>\n<pre>\n"
  .. "<strong>Input:</strong> nums = [3,2,4], target = 6\n<strong>Output:</strong> [1, 2]\n</pre>"
local BLOCK = '<div class="example-block">\n<p><strong>Input:</strong> <span class="example-io">s = &quot;a, b&quot;, k = 2'
  .. '</span></p>\n<p><strong>Output:</strong> <span class="example-io">&quot;b,a&quot;</span></p>\n'
  .. "<p><strong>Explanation:</strong></p></div>"
local DESIGN = "<pre>\n<strong>Input</strong>\n[&quot;LRUCache&quot;, &quot;put&quot;, &quot;get&quot;]\n[[2], [1, 1], [1]]\n"
  .. "<strong>Output</strong>\n[null, null, 1]\n\n<strong>Explanation</strong>\nLRUCache lRUCache = new LRUCache(2);\n</pre>"
do
  local function find(html, names, lines) return { expected.find("no-runs", expected.examples(html), names, lines) } end
  ok(
    "the <pre> form of an example",
    same(find(PRE, { "nums", "target" }, { "[2, 7,11,15]", "9" }), { "[0,1]", "the description's Example 1" }),
    show(expected.examples(PRE))
  )
  ok(
    "its second example, with other white space",
    same(find(PRE, { "nums", "target" }, { "[3,2,4]", "6" }), { "[1,2]", "the description's Example 2" })
  )
  ok(
    "the block form, with a comma inside a string",
    same(find(BLOCK, { "s", "k" }, { '"a, b"', "2" }), { '"b,a"', "the description's Example 1" }),
    show(expected.examples(BLOCK))
  )
  ok(
    "a class's example, whose input is two lines and whose output is the line below",
    same(
      find(DESIGN, nil, { '["LRUCache","put","get"]', "[[2],[1,1],[1]]" }),
      { "[null,null,1]", "the description's Example 1" }
    ),
    show(expected.examples(DESIGN))
  )
  ok("another input has no expected output", #find(PRE, { "nums", "target" }, { "[1,1]", "2" }) == 0)
  ok("other parameters' names", #find(PRE, { "nums", "k" }, { "[2,7,11,15]", "9" }) == 0)
  for name, html in pairs { ["none"] = vim.NIL, ["without examples"] = "<p>x</p>", ["empty"] = "" } do
    ok("a description " .. name .. ": no examples", same(expected.examples(html), {}))
  end

  expected.remember("two-sum", { "[1,1]", "2" }, "[0,1]", "run")
  local names = { "nums", "target" }
  ok(
    "LeetCode's answer to a run",
    same({ expected.find("two-sum", {}, names, { "[1, 1]", "2" }) }, { "[0,1]", "LeetCode's run" })
  )
  ok("is that problem's only", expected.find("three-sum", {}, names, { "[1,1]", "2" }) == nil)
  expected.remember("two-sum", { "[2,7,11,15]", "9" }, "[1,0]", "submission")
  ok(
    "LeetCode's answer comes before the description's",
    same(
      { expected.find("two-sum", expected.examples(PRE), names, { "[2,7,11,15]", "9" }) },
      { "[1,0]", "LeetCode's submission" }
    )
  )
  expected.remember("two-sum", { "[9]", "9" }, ("x"):rep(expected.MAX_BYTES + 1), "run")
  ok("a huge output is not remembered", expected.find("two-sum", {}, names, { "[9]", "9" }) == nil)
  collectgarbage()
  local kib = collectgarbage "count"
  local function long_input(i) return { "[" .. ("7,"):rep(100000) .. i .. "]", "0" } end
  for i = 1, 20 do
    expected.remember("long", long_input(i), "[" .. i .. "]", "run")
  end
  collectgarbage()
  kib = collectgarbage "count" - kib
  -- (Lua keeps its largest string buffer; the inputs are 4 MiB)
  ok("the inputs of remembered outputs are not kept", kib < 1024, kib .. " KiB")
  ok("and are told apart", expected.find("long", {}, names, long_input(7)) == "[7]")
  for i = 1, expected.MAX_REMEMBERED do
    expected.remember("two-sum", { "[" .. i .. "]", "0" }, "[]", "run")
  end
  ok("the oldest outputs are forgotten first", expected.find("two-sum", {}, names, { "[1,1]", "2" }) == nil)
  ok("the newest are kept", expected.find("two-sum", {}, names, { "[200]", "0" }) == "[]")
  expected.reset()
  ok("reset forgets them all", expected.find("two-sum", {}, names, { "[200]", "0" }) == nil)

  ok(
    "in any order",
    same({ expected.flags "<p>Return the answer in\n<strong>any&nbsp;order</strong>.</p>" }, { true, false })
  )
  ok("in any order, as plain text", same({ expected.flags "You can return the answer in any order." }, { true, false }))
  ok("several answers", same({ expected.flags "If there are many, return any of them." }, { false, true }))

  -- Runs `fn`, which has a second and a half: quadratic work on these sizes takes many times that.
  local function in_time(name, fn)
    local started = vim.uv.hrtime()
    fn()
    local ms = (vim.uv.hrtime() - started) / 1e6
    ok(name .. ": in linear time", ms < 1500, ms .. " ms")
  end
  for name, hostile in pairs {
    ["spaces inside a value"] = "Input: a = 1" .. (" "):rep(40000) .. "1\nOutput: 1",
    ["spaces alone"] = (" "):rep(100000),
    ["values"] = "Input: " .. ("a=,"):rep(40000) .. "\nOutput: 1",
    ["opening tags"] = ("<p"):rep(60000),
    ["ends of tags"] = (">"):rep(120000),
    ["entities"] = ("&"):rep(120000),
    ["inputs"] = ("Input: a = [\n"):rep(9000),
    ["spaces after a name"] = "Input: a" .. (" "):rep(120000) .. "\nOutput: 1",
  } do
    in_time("a description of " .. name, function() expected.examples(hostile) end)
    in_time("its wording: " .. name, function() expected.flags(hostile) end)
  end
  ok("a longer one is not read", #expected.examples((" "):rep(200000) .. PRE) == 0)
  local many = ("Input: a = 1\nOutput: 1\n"):rep(4000)
  local long = { "[" .. ("1,"):rep(10000) .. "1]" }
  in_time(
    "a long case looked up in thousands of examples",
    function() expected.find("s", expected.examples(many), { "a" }, long) end
  )
  ok("no more examples are read than a description has", #expected.examples(many) <= 20, #expected.examples(many))
  ok("a description as long as a real one is read", #expected.examples(("<p>x</p>"):rep(8000) .. PRE) == 2)
end

------------------------------------------------------------------------------------------------------ driver
local python = vim.fn.exepath "python3"
ok("there is a python3 to test with", python ~= "")
local PRELUDE = vim.fs.joinpath(repo, "lua/user/leetcode/prelude.py")
local runs = 0

-- Runs `code` as the solution of the problem `meta`, whose cases are `inputs` ({ line, line, expected = text }).
-- `change` may change the request. Returns the records, the process's result, and the job.
local function drive(meta, code, inputs, change)
  runs = runs + 1
  local dir = vim.fs.joinpath(scratch, tostring(runs))
  assert(vim.uv.fs_mkdir(dir, tonumber("700", 8)))
  local cases = {}
  for i, input in ipairs(inputs) do
    cases[i] = { index = i, lines = vim.list_slice(input, 1), expected = input.expected, expected_source = "a test" }
  end
  local job = {
    mode = "run",
    solution = vim.fs.joinpath(dir, "1.solution.py"),
    first_line = 5,
    code = vim.split(vim.text.indent(0, code), "\n"),
    prelude = PRELUDE,
    spec = assert(request.spec_of(meta)),
    cases = cases,
  }
  local built = vim.deepcopy(request.build(job))
  if change then change(built) end
  local request_path, results = vim.fs.joinpath(dir, "request.json"), vim.fs.joinpath(dir, "results.jsonl")
  request.write(request_path, built)
  local command = request.command(python, vim.fs.joinpath(repo, request.DRIVER), request_path, results)
  local ended = vim.system(command, { cwd = dir, text = true }):wait(60000)
  local file = io.open(results)
  local written = file and file:read "*a" or ""
  if file then file:close() end
  return report.records(written), ended, job
end

-- The records of the cases alone.
local function cases_of(...)
  local records, ended, job = drive(...)
  local cases = vim.tbl_filter(function(record) return record.event == "case" end, records)
  ok("a run without surprises prints nothing itself", ended.stderr == "" and ended.stdout == "", ended.stderr)
  return cases, records, job
end

do
  local cases, records = cases_of(
    TWO_SUM,
    [[
    class Solution:
        def twoSum(self, nums: List[int], target: int) -> List[int]:
            print("looking", target)
            print("to stderr", file=sys.stderr)
            stdout.write("by name\n")
            nums.sort()
            return [0, 1]
    ]],
    {
      { "[2,7]", "9", expected = "[0,1]" },
      { "[2,7]", "9", expected = "[1, 0]" },
      { "[2,7]", "9" },
      { "[2,7]", "9", expected = "not JSON" },
    },
    function(built) built.code = "import sys\n" .. built.code end
  )
  ok(
    "a run tells its start and its end",
    records[1].event == "start" and records[#records].event == "end",
    show(records)
  )
  ok("and its Python's version", records[1].python:match "^%d+%.%d+%.%d+$" ~= nil)
  ok("a case that is the same", cases[1].status == "ok" and cases[1].output == "[0,1]" and cases[1].compare == "same")
  ok(
    "what was printed, by whichever name",
    cases[1].printed == "looking 9\nto stderr\nby name\n" and not cases[1].printed_cut,
    show(cases[1].printed)
  )
  ok("prints belong to their own case", cases[2].printed == cases[1].printed)
  ok("a case that differs", cases[2].compare == "differs")
  ok("a case without an expected output is not compared", cases[3].compare == nil)
  ok("nor is one whose expected output is no JSON", cases[4].compare == "unknown")
  ok("a case's time", type(cases[1].ms) == "number" and cases[1].ms < 1000)
end

-- `body` is the method's, from line 7 of the solution's file on.
local function solution(signature, body)
  return ("class Solution:\n    def %s:\n%s"):format(signature, (vim.text.indent(8, body)))
end
local function one(meta, code, input, change)
  local cases, _, job = cases_of(meta, code, { input }, change)
  return cases[1] or {}, job
end

do
  local any_order = function(built) built.any_order = true end
  local code = solution("twoSum(self, nums, target)", "return [1, 0]")
  ok(
    "another order, where any will do",
    one(TWO_SUM, code, { "[1]", "1", expected = "[0,1]" }, any_order).compare == "same_any_order"
  )
  ok(
    "other items are no other order",
    one(TWO_SUM, code, { "[1]", "1", expected = "[0,2]" }, any_order).compare == "differs"
  )

  local function returns(kind, value, wanted)
    return one(
      a_function("f", { "a", "integer" }, kind),
      solution("f(self, a)", "return " .. value),
      { "1", expected = wanted }
    )
  end
  for _, row in ipairs {
    { "double", "0.1 + 0.2", "0.30000", "0.30000", "same_within" },
    { "double", "2", "2.00000", "2.00000", "same" },
    { "double", "0.5", "0.6", "0.50000", "differs" },
    { "boolean", "a == 1", "true", "true", "same" },
    { "integer", "True", "1", "true", "differs" },
    { "integer", "10 / 2", "5", "5.0", "differs" },
    { "long", "10 / 2", "5", "5.0", "differs" },
    { "integer[]", "[4 / 2]", "[2]", "[2.0]", "differs" },
    { "ListNode", "ListNode(4 / 2)", "[2]", "[2.0]", "differs" },
    { "double[]", "[1, 0.1 + 0.2]", "[1.0,0.3]", "[1.00000,0.30000]", "same_within" },
    { "double", "True", "1.0", "1.00000", "differs" },
    { "string", "'h\195\169\"'", '"h\195\169\\""', '"h\195\169\\""', "same" },
    { "ListNode", "ListNode(1, ListNode(2))", "[1,2]", "[1,2]", "same" },
    { "ListNode", "None", "[]", "[]", "same" },
    { "TreeNode", "TreeNode(1, None, TreeNode(2))", "[1,null,2]", "[1,null,2]", "same" },
    { "TreeNode", "None", "[]", "[]", "same" },
    { "list<list<integer>>", "[[1], [], [2, 3]]", "[[1],[],[2,3]]", "[[1],[],[2,3]]", "same" },
    { "list<ListNode>", "[None, ListNode(1)]", "[[],[1]]", "[[],[1]]", "same" },
  } do
    local case = returns(row[1], row[2], row[3])
    ok(("%s for %s"):format(row[2], row[1]), case.output == row[4] and case.compare == row[5], show(case))
  end
  local wrong = returns("integer[]", "7")
  ok(
    "a value of another type",
    wrong.status == "error" and wrong.error.message:find("returned a int", 1, true) ~= nil,
    show(wrong)
  )
  local cyclic = one(
    a_function("f", { "a", "integer" }, "ListNode"),
    solution("f(self, a)", "node = ListNode(1)\nnode.next = node\nreturn node"),
    { "1" }
  )
  ok(
    "a linked list with a cycle",
    cyclic.status == "error" and cyclic.error.message:find("cycle", 1, true) ~= nil,
    show(cyclic)
  )
  local looped = one(
    a_function("f", { "a", "integer" }, "TreeNode"),
    solution("f(self, a)", "node = TreeNode(1)\nnode.left = node\nreturn node"),
    { "1" }
  )
  ok(
    "a tree with a cycle",
    looped.status == "error" and has(looped.error.message, "the tree returned has a cycle"),
    show(looped)
  )
  local digits = returns("integer", "10 ** 5000")
  ok(
    "an integer Python does not write says so",
    digits.status == "error" and has(digits.error.message, "cannot be written: Exceeds the limit (4300 digits)"),
    show(digits)
  )
  local surrogate = returns("string", [["\ud800"]])
  ok("half of a surrogate pair does not break the results", surrogate.status == "ok", show(surrogate))
end

do
  local takes = a_function(
    "f",
    { "head", "ListNode", "root", "TreeNode", "c", "character", "x", "double", "names", "string[]" },
    "string"
  )
  local case = one(
    takes,
    solution(
      "f(self, head, root, c, x, names)",
      'return f"{head.next.val} {root.left} {root.right.val} {c} {x!r} {names}"'
    ),
    { "[1,2]", "[1,null,3]", '"q"', "1", '["a"]' }
  )
  ok("every kind of argument", case.output == [["2 None 3 q 1.0 ['a']"]], show(case))

  local in_place = a_function("f", { "nums", "integer[]" }, "void", { output = { paramindex = 0 } })
  ok(
    "a parameter changed in place",
    one(in_place, solution("f(self, nums)", "nums.reverse()"), { "[1,2]", expected = "[2,1]" }).compare == "same"
  )
  local cut = a_function("f", { "nums", "integer[]" }, "integer", { output = { paramindex = 0, size = "ret" } })
  ok(
    "and cut to the length returned",
    one(cut, solution("f(self, nums)", "nums[0] = 9\nreturn 1"), { "[1,2]", expected = "[9]" }).compare == "same"
  )
  local none = one(cut, solution("f(self, nums)", "pass"), { "[1,2]" })
  ok(
    "which has to be a length",
    none.status == "error" and none.error.message:find("NoneType", 1, true) ~= nil,
    show(none)
  )

  local lru = [[
  class LRUCache:
      def __init__(self, capacity):
          self.kept = OrderedDict()
          self.capacity = capacity
      def get(self, key):
          return self.kept.get(key, -1)
      def put(self, key, value):
          self.kept[key] = value
  ]]
  local calls = { '["LRUCache","put","get","get"]', "[[2],[1,1],[1],[2]]", expected = "[null,null,1,-1]" }
  case = one(LRU, lru, calls)
  ok("a class", case.output == "[null,null,1,-1]" and case.compare == "same", show(case))
  local unordered = one(
    LRU,
    lru,
    { calls[1], calls[2], expected = "[null,null,-1,1]" },
    function(built) built.any_order = true end
  )
  ok("a class's outputs have an order", unordered.compare == "differs")
  local queue = {
    classname = "MyQueue",
    constructor = { params = {} },
    methods = { { name = "size", params = {}, ["return"] = { type = "integer" } } },
    systemdesign = true,
  }
  case = one(
    queue,
    "class MyQueue:\n    def __init__(self):\n        self.n = 3\n    def size(self):\n        return self.n",
    { '["MyQueue","size"]', "[[],[]]", expected = "[null,3]" }
  )
  ok("a class whose constructor and methods take nothing", case.compare == "same", show(case))
  local bad = one(LRU, lru, { '["LRUCache","__init__"]', "[[2],[3]]" })
  ok(
    "a call that is no method of the problem's",
    bad.status == "bad_input" and bad.error.message:find("call 2", 1, true) ~= nil,
    show(bad)
  )
  bad = one(LRU, lru, { '["LRUCache",["get"]]', "[[2],[3]]" })
  ok("a call that is no name", bad.status == "bad_input", show(bad))
end

do
  local code = solution("twoSum(self, nums, target)", "if target == 1:\n    return nums[10]\nreturn []")
  local cases, _, job = cases_of(TWO_SUM, code, {
    { "[1]", "1" },
    { "[1]", "2", expected = "[]" },
    { "[1]", '"x"' },
    { "[1", "2" },
    { "[1]" },
  })
  local failure = cases[1].error
  ok(
    "an error's message",
    cases[1].status == "error" and failure.message == "IndexError: list index out of range",
    show(failure)
  )
  ok(
    "and the line of the solution's file it is at",
    same(failure.frames, { { 8, "twoSum", "return nums[10]" } }),
    show(failure.frames)
  )
  ok("the cases after an error run", cases[2].compare == "same")
  ok(
    "a value of the wrong type",
    cases[3].status == "bad_input" and cases[3].error.message == "line 2 (target) is not an integer"
  )
  ok(
    "a value that is no JSON",
    cases[4].status == "bad_input" and cases[4].error.message == "line 1 (nums) is not a JSON value"
  )
  ok("too few lines", cases[5].status == "bad_input")
  ok(
    "the driver writes no bytecode beside itself",
    vim.uv.fs_stat(vim.fs.joinpath(repo, "lua/user/leetcode/localrun/__pycache__")) == nil
  )
  ok("nor beside the solution", vim.uv.fs_stat(vim.fs.joinpath(vim.fs.dirname(job.solution), "__pycache__")) == nil)

  local deep =
    one(TWO_SUM, solution("twoSum(self, nums, target)", "return self.twoSum(nums, target + 1)"), { "[1]", "1" })
  ok("endless recursion ends as an error", deep.status == "error", show(deep):sub(1, 400))
  ok(
    "of whose frames only the ends are kept",
    #deep.error.frames == 6 and deep.error.skipped > 1000,
    show(deep.error.skipped)
  )

  local memo = a_function("f", { "n", "integer" }, "integer")
  for name, body in pairs {
    ["plain"] = "class Solution:\n    def f(self, n):\n        return 0 if n == 0 else 1 + self.f(n - 1)",
    ["memoised"] = "class Solution:\n    @cache\n    def f(self, n):\n        return 0 if n == 0 else 1 + self.f(n - 1)",
  } do
    local case = one(memo, body, { "90000", expected = "90000" })
    ok(("a %s recursion 90000 deep"):format(name), case.compare == "same", show(case):sub(1, 400))
  end
  local lower = request.with_stack { "sh", "-c", "ulimit -s" }
  local bounded =
    vim.system(vim.list_extend({ "sh", "-c", 'ulimit -H -s 16384; exec "$@"', "sh" }, lower), { text = true }):wait()
  ok(
    "a system that allows no such stack gives what it allows",
    bounded.stdout == "16384\n" and bounded.stderr == "",
    show(bounded)
  )

  local annotated = "@dataclass\nclass Pair:\n    value: int\n    next: %s = None\n"
    .. "class Solution:\n    def f(self, n: int) -> int:\n        return Pair(n).value"
  for name, annotated_code in pairs {
    ["a quoted annotation"] = "from dataclasses import dataclass\n" .. annotated:format '"Pair"',
    ["annotations kept as text"] = "from __future__ import annotations\nfrom dataclasses import dataclass\n"
      .. annotated:format "Pair",
  } do
    local case = one(memo, annotated_code, { "3", expected = "3" })
    ok("a dataclass with " .. name, case.compare == "same", show(case))
  end

  local function limited(body, change)
    return one(TWO_SUM, solution("twoSum(self, nums, target)", body), { "[1]", "1" }, change)
  end
  local function half_a_second(built) built.limits.case_seconds = 0.5 end
  local slow = limited("while True:\n    try:\n        while True: pass\n    except Exception: pass", half_a_second)
  ok(
    "the time limit, past an `except Exception`",
    slow.status == "time_limit" and slow.ms >= 500 and slow.ms < 3000,
    show(slow)
  )
  ok("names the line it ended at", slow.error.frames[1][1] >= 7, show(slow.error))
  local asleep = limited("time.sleep(60)", function(built)
    built.code = "import time\n" .. built.code
    half_a_second(built)
  end)
  ok("the time limit, in a sleep", asleep.status == "time_limit", show(asleep))
  local swallowed = limited("try:\n    while True: pass\nexcept: pass\nreturn [0, 1]", half_a_second)
  ok("the time limit, taken by a bare `except`", swallowed.status == "time_limit", show(swallowed))
  local big = limited "x = [0] * (1 << 40)"
  ok("the memory limit", big.status == "error" and big.error.type == "MemoryError", show(big))
  local chatty = limited 'print("x" * 100000)\nprint("more")\nreturn []'
  ok("prints are cut at 64 KiB", #chatty.printed == 65536 and chatty.printed_cut, #chatty.printed)
  local long = limited "return [1] * 100000"
  ok("so is an output", #long.output == 65536 and long.output_bytes == 200001, long.output_bytes)
  ok("exit() is an error", limited("exit()").error.type == "SystemExit")
  local shout = limited 'raise ValueError("x" * 100000)'
  ok("a message is cut at 8 KiB", #shout.error.message == 8192, #shout.error.message)

  local records, ended =
    drive(TWO_SUM, solution("twoSum(self, nums, target)", "import os\nos._exit(3)"), { { "[1]", "1" } })
  ok(
    "a solution that ends the process leaves no end",
    records[#records].event == "start" and ended.code == 3,
    show(records)
  )
end

do
  local function not_run(name, meta, code, wanted, line)
    local records = drive(meta, code, { { "1" } })
    local said = records[1] or {}
    ok(
      name,
      #records == 1 and said.event == "refused" and said.reason:find(wanted, 1, true) ~= nil and said.line == line,
      show(records)
    )
  end
  local f = a_function("f", { "a", "integer" }, "integer")
  not_run("a syntax error", f, "class Solution:\n    def f(self, a):\n        return (", "syntax error", 7)
  not_run("an error as the solution is loaded", f, "x = 1\ny = [][1]", "IndexError", 6)
  not_run("exit() as it is loaded", f, "exit()", "SystemExit", 5)
  not_run("no class Solution", f, "def f(a): return a", "no class Solution with a method f")
  not_run("a type local runs do not have", a_function("f", { "a", "NestedInteger" }, "integer"), "", "NestedInteger")
  local records = drive(f, solution("f(self, a)", "return a"), { { "1" } }, function(built) built.version = 99 end)
  ok("a request of another version", records[1].event == "refused", show(records))
  local loaded = one(f, 'print("loading")\n' .. solution("f(self, a)", "return a"), { "1" })
  ok("prints of the solution's loading go to the first case", loaded.printed == "loading\n", show(loaded))
end

-- The class, the methods and the arguments are LeetCode's to name: only what the solution's code defines may answer.
do
  local LRU_CODE = "class LRUCache:\n    def get(self, key):\n        return 1"
  local function class_of(name, constructor, method, returns)
    return {
      classname = name,
      constructor = { params = params(constructor) },
      methods = { { name = method, params = {}, ["return"] = { type = returns } } },
      systemdesign = true,
    }
  end
  local function not_run(name, meta, code, input)
    local records = drive(meta, code, { input })
    ok(name .. ": refused", #records == 1 and records[1].event == "refused", show(records))
  end
  local marker, kept = vim.fs.joinpath(scratch, "marker"), vim.fs.joinpath(scratch, "kept")
  not_run(
    "a class that evaluates its argument",
    class_of("ForwardRef", { "a", "string" }, "evaluate", "string"),
    LRU_CODE,
    { '["ForwardRef","evaluate"]', vim.json.encode { { ("__import__('os').system('touch %s')"):format(marker) }, {} } }
  )
  ok("and nothing was evaluated", vim.uv.fs_stat(marker) == nil)
  vim.fn.writefile({ "keep me" }, kept)
  not_run(
    "a class that opens files",
    class_of("FileIO", { "a", "string", "b", "string" }, "close", "void"),
    LRU_CODE,
    { '["FileIO","close"]', vim.json.encode { { kept, "w" }, {} } }
  )
  ok("and no file was emptied", vim.uv.fs_stat(kept).size == #"keep me\n")

  local a_method = "    def size(self):\n        return 1"
  for name, row in pairs {
    ["a class the prelude defines"] = { "TreeNode", "size", "x = 1" },
    ["another name for a library's class"] = { "Box", "popitem", "Box = dict" },
    ["a method a library's class gives"] = { "Box", "popitem", "class Box(OrderedDict):\n" .. a_method },
    ["a method a library's class gives before the solution's own base class"] = {
      "Box",
      "clear",
      "class Base:\n    def clear(self):\n        pass\nclass Box(OrderedDict, Base):\n    pass",
    },
  } do
    local calls = { vim.json.encode { row[1], row[2] }, "[[],[]]" }
    not_run(name, class_of(row[1], {}, row[2], "void"), row[3], calls)
  end
  for name, code in pairs {
    ["a class of its own"] = "class Box:\n" .. a_method,
    ["one that extends a library's"] = "class Box(OrderedDict):\n" .. a_method,
    ["a method of a base class of its own"] = "class Base:\n" .. a_method .. "\nclass Box(Base):\n    pass",
    ["a class with a cached method"] = "class Box:\n    @cache\n" .. a_method,
  } do
    local calls = { '["Box","size"]', "[[],[]]", expected = "[null,1]" }
    ok(name .. " runs", one(class_of("Box", {}, "size", "integer"), code, calls).compare == "same")
  end

  local function a_method_of(name) return a_function(name, { "a", "string" }, "string") end
  for name, row in pairs {
    ["a method a library's class gives Solution"] = { "fromkeys", "class Solution(OrderedDict):\n    pass" },
    ["a Solution that is a library's class"] = { "fromkeys", "Solution = OrderedDict" },
    ["a method of every class's own class"] = { "mro", "class Solution:\n    pass" },
    ["a library's function kept in Solution"] = {
      "system",
      "import os\nclass Solution:\n    system = staticmethod(os.system)",
    },
    ["a library's class kept in Solution"] = { "opened", "class Solution:\n    opened = FileIO" },
    ["a Solution that is no class"] = { "upper", 'Solution = "x"' },
  } do
    not_run(name, a_method_of(row[1]), row[2], { vim.json.encode(kept) })
  end
  for name, decorated in pairs {
    ["a static method"] = "    @staticmethod\n    def f(a):\n        return a",
    ["a class method"] = "    @classmethod\n    def f(cls, a):\n        return a",
    ["a cached method"] = "    @lru_cache(None)\n    def f(self, a):\n        return a",
    ["a lambda"] = "    f = lambda self, a: a",
  } do
    local case = one(a_method_of "f", "class Solution:\n" .. decorated, { '"x"', expected = '"x"' })
    ok(name .. " of the solution's runs", case.compare == "same", show(case))
  end
end

-- What ends a run when Neovim does not: a solution that catches everything, and starts a process of its own.
do
  local HOLDS_ON = [[
import subprocess, time
class Solution:
    def f(self, a):
        subprocess.Popen(["sleep", "%s"])
        while True:
            try:
                time.sleep(60)
            except BaseException:
                pass]]
  local function alive(seconds)
    return vim.trim(vim.system({ "pgrep", "-f", "^sleep " .. seconds }, { text = true }):wait().stdout or "") ~= ""
  end
  local dir = vim.fs.joinpath(scratch, "alone")
  assert(vim.uv.fs_mkdir(dir, tonumber("700", 8)))
  local function command_for(seconds, limits, code)
    local built = request.build {
      mode = "run",
      solution = vim.fs.joinpath(dir, "1.solution.py"),
      first_line = 1,
      code = vim.split(code or HOLDS_ON:format(seconds), "\n"),
      prelude = PRELUDE,
      spec = assert(request.spec_of(a_function("f", { "a", "integer" }, "integer"))),
      cases = { { index = 1, lines = { "1" } } },
    }
    built.limits = vim.tbl_extend("force", built.limits, limits)
    local path = vim.fs.joinpath(dir, seconds .. ".json")
    request.write(path, built)
    return request.command(python, vim.fs.joinpath(repo, request.DRIVER), path, path .. ".results")
  end

  local ended, ended_in_c
  local limits = { case_seconds = 0.5, run_seconds = 1 }
  -- (`detach`: a process group of its own, as a local run has)
  vim.system(command_for("98721", limits), { cwd = dir, detach = true }, function(done) ended = done end)
  -- (C code that neither takes a signal nor lets another thread run)
  local in_c = "from collections import deque\nfrom itertools import repeat\n"
    .. "class Solution:\n    def f(self, a):\n        deque(repeat(0), maxlen=0)"
  vim.system(command_for("98723", limits, in_c), { cwd = dir, detach = true }, function(done) ended_in_c = done end)
  ok("(it holds on)", vim.wait(3000, function() return alive "98721" end, 50) and ended == nil)
  vim.wait(12000, function() return not alive "98721" and ended ~= nil and ended_in_c ~= nil end, 50)
  ok("a run ends at its limit by itself, with what the solution had started", ended ~= nil and not alive "98721")
  ok("so does one that is held up in C code", ended_in_c ~= nil, show(ended_in_c))

  local starts = "import subprocess, sys, time\n"
    .. "subprocess.Popen(sys.argv[1:], start_new_session=True)\ntime.sleep(60)"
  local parent = vim.system(
    vim.list_extend({ python, "-c", starts }, command_for("98722", { run_seconds = 60 })),
    { cwd = dir },
    function() end
  )
  ok("(a run whose parent will die)", vim.wait(5000, function() return alive "98722" end, 50))
  parent:kill "sigkill"
  ok(
    "a run ends soon after the process that started it was killed",
    vim.wait(5000, function() return not alive "98722" end, 50)
  )
  vim.system({ "pkill", "-9", "-f", "^sleep 9872|9872[123].json" }):wait()
end

do
  local cases, _, job =
    cases_of(TWO_SUM, solution("twoSum(self, nums, target)", "return [0, 1]"), { { "[1]", "1", expected = "[0,1]" } })
  ok("(a run for the debugger's request)", cases[1].compare == "same")
  job.mode = "debug"
  local path = vim.fs.joinpath(scratch, "debug.json")
  request.write(path, request.build(job))
  local said = vim
    .system(request.command(python, vim.fs.joinpath(repo, request.DRIVER), path), { cwd = scratch, text = true })
    :wait(30000)
  ok(
    "under a debugger the result is printed",
    said.stdout == "LeetCode case 1: output [0,1]; expected [0,1] (a test): same\n"
      and said.stderr == ""
      and said.code == 0,
    show(said)
  )
end

------------------------------------------------------------------------------------------------------ report
local KEY = "<Leader>Lr"
local FINE = { code = 0, signal = 0, stderr = "" }
local function shown_of(records, job, more)
  local model, summary = report.model(
    records,
    vim.tbl_extend("force", {
      job = job,
      labelled = true,
      many_answers = false,
      run_key = KEY,
      ended = FINE,
    }, more or {})
  )
  local function lines(case)
    local text, marks, places = render.result(model, case, { "nums", "target" }, "HINT")
    return table.concat(text, "\n"), marks, places
  end
  return model, summary, lines
end
do
  local code = solution(
    "twoSum(self, nums, target)",
    'print("p", target)\nif target == 3: return nums[10]\nif target == 4: return undefined_name\nreturn [0, 1]'
  )
  local _, records, job = cases_of(TWO_SUM, code, {
    { "[2,7]", "1", expected = "[0,1]" },
    { "[2,7]", "2", expected = "[1,0]" },
    { "[2,7]", "3" },
    { "[2,7]", "4" },
    { "[2,7]", "5" },
  })
  local model, summary, lines = shown_of(records, job)
  ok(
    "the summary counts",
    summary == "5 cases: 1 same as expected, 1 differs, 2 with an error, 1 not compared",
    summary
  )
  ok("the first case that did not pass is selected", model.first_failed == 2)
  local passes = {}
  for i = 1, 5 do
    passes[i] = tostring(model.cases[i].pass)
  end
  ok("the cases' marks", same(passes, { "true", "false", "false", "false", "nil" }), show(passes))
  local first = lines(1)
  ok("a local run is headed as no verdict", vim.startswith(first, "Local run: not LeetCode's verdict\n"), first)
  ok("and names its Python", first:find "\nPython %d+%.%d+%.%d+ of this machine" ~= nil, first)
  ok(
    "a case: status, input, prints, output, and where the expected output is from",
    first:find "\nCase 1: same as expected    %d+%.%d+ ms\nInput\n  nums =   %[2,7%]\n  target = 1\nPrinted\n  p 1\nOutput\n  %[0,1%]\nExpected %(a test%)\n  %[0,1%]\n"
      ~= nil,
    first
  )
  local third, _, places = lines(3)
  ok(
    "an error and its line",
    third:find("IndexError: list index out of range\n  line 8  twoSum: if target == 3: return nums[10]", 1, true) ~= nil,
    third
  )
  ok(
    "which the panel can go to",
    #places == 1 and places[1].line == 8 and vim.split(third, "\n")[places[1].row]:find "^  line 8" ~= nil,
    show(places)
  )
  ok("a name LeetCode may predefine", (lines(4)):find("LeetCode may predefine this name", 1, true) ~= nil, (lines(4)))
  ok("a case with nothing to compare names the key that tells", (lines(5)):find(KEY, 1, true) ~= nil, (lines(5)))
  local every = {}
  for i = 1, 5 do
    every[i] = lines(i)
  end
  local all = table.concat(every, "\n")
  ok("never the words of a verdict", not all:find "Accepted" and not all:find "Wrong Answer", all)

  model, _, lines = shown_of(records, job, { many_answers = true })
  ok(
    "where several answers will do, a different one is not marked",
    model.cases[2].pass == nil and model.first_failed == 3
  )
  ok("and says so", (lines(2)):find("takes more than one answer", 1, true) ~= nil)

  local groups, group_records, group_job = cases_of(
    a_function("f", { "a", "integer" }, "integer[][]"),
    solution("f(self, a)", "return [[3], [2, 1]]"),
    { { "1", expected = "[[1,2],[3]]" }, { "1", expected = "[[2,1],[3]]" } }
  )
  ok("(the order inside a list counts)", groups[1].compare == "differs")
  local ONLY_OUTER = "Only the order of the outer list was disregarded"
  _, _, lines = shown_of(group_records, group_job)
  ok("where the order counts nothing is said of it", not has(lines(1), ONLY_OUTER), (lines(1)))
  group_job.any_order = true
  _, _, lines = shown_of(group_records, group_job)
  ok("where it does not, the user is told what was compared", has(lines(1), ONLY_OUTER), (lines(1)))
  job.any_order = true
  _, _, lines = shown_of(records, job)
  ok("a list without lists in it needs no such remark", not has(lines(2), ONLY_OUTER), (lines(2)))
  job.any_order = nil

  local early = vim.list_slice(records, 1, 3)
  for name, ended in pairs {
    ["Stopped by you."] = { stopped = "user", code = 0, signal = 9, stderr = "" },
    ["Stopped: the run took too long"] = { stopped = "time", code = 0, signal = 9, stderr = "" },
    ["Stopped: too much was printed"] = { stopped = "output", code = 0, signal = 9, stderr = "xxx" },
    ["The run was ended by signal 11."] = { code = 0, signal = 11, stderr = "Fatal Python error" },
    ["The run ended early, with exit code 3."] = { code = 3, signal = 0, stderr = "" },
  } do
    model, summary, lines = shown_of(early, job, { ended = ended })
    local text = lines(3)
    ok("a run that did not finish says why: " .. name, text:find(name, 1, true) ~= nil, text)
    ok(
      "and in which case it ended",
      text:find("Case 3: did not finish", 1, true) ~= nil
        and summary:find("1 not finished, 2 without a result", 1, true) ~= nil,
      summary
    )
    ok(
      "the driver's last words show for a crash only",
      (text:find("Fatal Python", 1, true) ~= nil) == (ended.signal == 11),
      text
    )
  end
  _, summary, lines = shown_of(early, job, { ended = { code = 0, signal = 0, stderr = "", unread = true } })
  ok(
    "results that were cut say so",
    has(lines(3), "too long to be read as a whole") and has(summary, "3 without a result"),
    lines(3)
  )
  model = shown_of({}, job, { ended = { code = 1, signal = 0, stderr = "" } })
  ok("no records at all", #model.cases == 5 and model.first_failed == nil)

  _, summary, lines = shown_of({ { event = "refused", reason = "the solution has a syntax error: x", line = 8 } }, job)
  local text, _, at = lines(1)
  ok(
    "nothing was run",
    summary == "nothing was run" and text:find("syntax error: x\n  line 8  if target == 3", 1, true) ~= nil,
    text
  )
  ok("a syntax error's line can be gone to", at[1].line == 8)

  -- (the solution can write to the results file)
  local forged =
    report.records '{"event":"case","index":1,"status":"error","error":{"frames":[1,["x"],{}],"skipped":"y","message":7}}\n[]\n7\n{"event":3}\n{"event":"case","index":2,"output":{"a":1},"ms":"z","printed":[1]}\n{"event":"ca'
  ok("records of another form are left out", #forged == 2, show(forged))
  ok("and their fields count as absent", pcall(shown_of, forged, job))
  for _, index in ipairs { "NaN", "-1", "1.5", "99", '"1"', "[1]", "1e999", "null" } do
    local records_at = report.records(('{"event":"case","index":%s,"status":"ok","output":"forged"}'):format(index))
    local fine, at_index = pcall(shown_of, records_at, job)
    ok(
      ("a record for the case %s is none"):format(index),
      #records_at == 1
        and fine
        and vim.iter(at_index.cases):all(function(shown_case) return shown_case.output == nil end),
      show(at_index)
    )
  end
  local function places_at(line_of_frame)
    local records_at = report.records(
      ('{"event":"case","index":1,"status":"error","error":{"message":"m","frames":[[%s,"f","s"]],"skipped":0}}'):format(
        line_of_frame
      )
    )
    local _, _, draw = shown_of(records_at, job)
    return #select(3, draw(1))
  end
  ok("a frame at a line of the file", places_at "7" == 1)
  for _, bad in ipairs { "0", "-3", "1.5", "NaN", "1e999" } do
    ok(("a frame at line %s is none"):format(bad), places_at(bad) == 0)
  end
  _, _, lines = shown_of(report.records '{"event":"refused","reason":"r","line":0}', job)
  ok("nor is a syntax error at line 0", #select(3, lines(1)) == 0)
  local flood = { { event = "case", index = 1, status = "error", error = { message = "m", frames = {} } } }
  for i = 1, 200000 do
    flood[1].error.frames[i] = { 7, "f", "s" }
  end
  _, _, lines = shown_of(flood, job)
  ok("a flood of frames is cut", #vim.split((lines(1)), "\n") < 60, #vim.split((lines(1)), "\n"))
  model, _, lines = shown_of({ { event = "case", index = 1, status = "ok", output = "a\226\128\174b", ms = 1 } }, job)
  ok("invisible characters are spelled out", (lines(1)):find("a<U+202E>b", 1, true) ~= nil and model ~= nil, (lines(1)))

  text = table.concat((render.result(report.running(2, "KEY"), 1, nil, "HINT")), "\n")
  ok("while it runs", text == "Local run: not LeetCode's verdict\nRunning 2 cases... KEY stops it.\n\nHINT", text)
end

------------------------------------------------------------------------------------------ what LeetCode expects
do
  local shape = { lines = 2, examples = {} }
  local sent = { kind = "run", cases = { { "[1]", "1" }, { "[2]", "2" } }, shape = shape }
  local answer = { status_code = 10, expected_code_answer = { "[0]", "[1]", "" } }
  ok(
    "a run's expected outputs, by case",
    same(result.expected_outputs(answer, sent), {
      { lines = { "[1]", "1" }, output = "[0]" },
      { lines = { "[2]", "2" }, output = "[1]" },
    })
  )
  ok(
    "none when a run failed",
    #result.expected_outputs({ status_code = 15, expected_code_answer = { "[0]" } }, sent) == 0
  )
  local submitted = { kind = "submission", cases = {}, shape = shape }
  ok(
    "a submission's, for the case it failed at",
    same(
      result.expected_outputs({ status_code = 11, last_testcase = "[3]\n3", expected_output = "[7]" }, submitted),
      { { lines = { "[3]", "3" }, output = "[7]" } }
    )
  )
  ok(
    "none for a case of another length",
    #result.expected_outputs({ status_code = 11, last_testcase = "[3]", expected_output = "[7]" }, submitted) == 0
  )
  ok(
    "nor for an answer of another form",
    #result.expected_outputs({ status_code = 10, expected_code_answer = 7 }, sent) == 0
  )
end

vim.fn.delete(scratch, "rf")
harness.report()
