-- The request of driver.py, which runs a solution on this machine, and the problem's shape in it, read from
-- LeetCode's metadata. That is untrusted text: every name and type is checked against a pattern here and again by
-- the driver (which alone knows the types it supports), and none of it becomes code or a command. Pure Lua: it
-- loads in a Neovim without the configuration.
local M = {}

--- The version of the request's form, which driver.py checks.
M.VERSION = 1

--- What a local run is given: seconds for one case, bytes of printed text and of output kept per case, and
--- bytes of memory.
M.LIMITS = { case_seconds = 5, printed_bytes = 64 * 1024, output_bytes = 64 * 1024, memory_bytes = 1024 * 1024 * 1024 }

-- The stack Python starts with, in KiB: room for as deep a recursion as driver.py allows. Only what a recursion uses
-- of it counts to memory_bytes.
local STACK_KIB = 256 * 1024

--- The seconds a run of `count` cases may take as a whole: what ends a solution that a case's own limit does not.
---@param count integer
---@return number
function M.run_seconds(count) return M.LIMITS.case_seconds * count + 10 end

--- The driver, on 'runtimepath': the one place for its path.
M.DRIVER = "lua/user/leetcode/localrun/driver.py"

--- The language local runs support, as leetcode.nvim names it.
M.LANGUAGE = "python3"

local MAX_PARAMS, MAX_METHODS, NAME_MAX_BYTES = 20, 100, 64

--- Why a local run cannot run a problem.
M.NO_METADATA = "LeetCode sent no usable description of what this problem's code takes."
M.MANUAL = "LeetCode runs this problem with a driver of its own (a list with a cycle, say), which a local run "
  .. "does not have."
M.JUDGED = "this problem's output is checked by LeetCode's own code, which a local run does not have."
M.UNKNOWN_SHAPE = "LeetCode describes this problem in a form local runs do not read."

---@class user.leetcode.localrun.Param
---@field name string
---@field type string LeetCode's name of the type ("integer[]")

---@class user.leetcode.localrun.Spec what a problem's code is, for driver.py
---@field kind "function"|"class"
---@field name string? a function's
---@field params user.leetcode.localrun.Param[]? a function's
---@field return string? a function's type of result ("void" for none)
---@field output { param: integer, size: string? }? a function's output is this parameter (from 0) after the call
---@field class string? a class's name
---@field constructor user.leetcode.localrun.Param[]? a class's
---@field methods { name: string, params: user.leetcode.localrun.Param[], return: string }[]? a class's

-- (no leading underscore: no name of Python's own is looked up)
local function is_name(text)
  return type(text) == "string" and #text <= NAME_MAX_BYTES and text:match "^[A-Za-z][A-Za-z0-9_]*$" ~= nil
end

local function is_type(text)
  return type(text) == "string" and #text <= NAME_MAX_BYTES and text:match "^[A-Za-z0-9_<>%[%] ]+$" ~= nil
end

-- The parameters `list` describes, or nil when it is no list of at most MAX_PARAMS names and types.
local function params_of(list, least)
  if type(list) ~= "table" or not vim.islist(list) or #list < least or #list > MAX_PARAMS then return nil end
  local params = {}
  for _, param in ipairs(list) do
    if type(param) ~= "table" or not is_name(param.name) or not is_type(param.type) then return nil end
    params[#params + 1] = { name = param.name, type = param.type }
  end
  return params
end

local function return_of(described)
  local kind = type(described) == "table" and described.type or nil
  return is_type(kind) and kind or nil
end

local function function_of(meta)
  local params, returns = params_of(meta.params, 1), return_of(meta["return"])
  if not is_name(meta.name) or not params or not returns then return nil, M.UNKNOWN_SHAPE end
  local output = nil
  if not vim.isnil(meta.output) then
    local described = type(meta.output) == "table" and meta.output or {}
    local index, size = described.paramindex, described.size
    if vim.isnil(size) then size = nil end
    local known = type(index) == "number" and index % 1 == 0 and index >= 0 and index < #params
    if not known or (size ~= nil and size ~= "ret") then return nil, M.JUDGED end
    output = { param = index, size = size }
  elseif returns == "void" then
    return nil, M.JUDGED
  end
  return { kind = "function", name = meta.name, params = params, ["return"] = returns, output = output }
end

local function class_of(meta)
  local constructor = params_of(type(meta.constructor) == "table" and meta.constructor.params or nil, 0)
  local described = meta.methods
  local listed = type(described) == "table" and vim.islist(described) and #described >= 1 and #described <= MAX_METHODS
  if not is_name(meta.classname) or not constructor or not listed then return nil, M.UNKNOWN_SHAPE end
  local methods = {}
  for _, method in ipairs(described) do
    local params = type(method) == "table" and params_of(method.params, 0) or nil
    local returns = params and return_of(method["return"])
    if not params or not returns or not is_name(method.name) then return nil, M.UNKNOWN_SHAPE end
    methods[#methods + 1] = { name = method.name, params = params, ["return"] = returns }
  end
  return { kind = "class", class = meta.classname, constructor = constructor, methods = methods }
end

--- What the problem with LeetCode's decoded metadata `meta` takes; or nil and why a local run cannot run it
--- (a text for the user, of fixed words).
---@param meta any
---@return user.leetcode.localrun.Spec?
---@return string? refusal
function M.spec_of(meta)
  if type(meta) ~= "table" then return nil, M.NO_METADATA end
  if meta.manual == true then return nil, M.MANUAL end
  if meta.systemdesign == true then return class_of(meta) end
  return function_of(meta)
end

--- How many lines one case of `spec` has: one per parameter, or a class's two (the calls, their arguments).
---@param spec user.leetcode.localrun.Spec
---@return integer
function M.case_lines(spec) return spec.kind == "class" and 2 or #spec.params end

---@class user.leetcode.localrun.Case
---@field index integer
---@field lines string[]
---@field expected string? the output LeetCode expects, when it is known
---@field expected_source string? where that is from, in words of ours

---@class user.leetcode.localrun.Job what a run needs besides the problem's shape
---@field mode "run"|"debug"
---@field solution string the solution file's path: frames and breakpoints are in that file
---@field first_line integer the line of the file the code starts at
---@field code string[] the code between the markers
---@field prelude string the path of the names LeetCode predefines (lua/user/leetcode/prelude.py)
---@field spec user.leetcode.localrun.Spec
---@field cases user.leetcode.localrun.Case[]
---@field any_order boolean? the description takes the answer in any order

--- The request for `job`, as a table to encode.
---@param job user.leetcode.localrun.Job
---@return table
function M.build(job)
  return {
    version = M.VERSION,
    mode = job.mode,
    solution = job.solution,
    first_line = job.first_line,
    code = table.concat(job.code, "\n"),
    prelude = job.prelude,
    problem = job.spec,
    cases = job.cases,
    any_order = job.any_order == true,
    limits = vim.tbl_extend("error", M.LIMITS, { run_seconds = M.run_seconds(#job.cases) }),
  }
end

--- Writes `request` to the new file `path`, which only the user can read.
---@param path string
---@param request table
function M.write(path, request)
  local fd = assert(vim.uv.fs_open(path, "wx", tonumber("600", 8)))
  local text = vim.json.encode(request)
  local written, err = vim.uv.fs_write(fd, text)
  assert(vim.uv.fs_close(fd))
  if written ~= #text then error(("could not write %s: %s"):format(path, err or "only part of it was written"), 0) end
end

--- `command`, started with a stack for deep recursions, or as large a one as this system allows. Python reads the
--- size as it starts, so the driver cannot set it for itself.
---@param command string[]
---@return string[]
function M.with_stack(command)
  local script = ('ulimit -S -s %d 2>/dev/null || ulimit -S -s "$(ulimit -H -s)"; exec "$@"'):format(STACK_KIB)
  return vim.list_extend({ "/bin/sh", "-c", script, "sh" }, command)
end

--- The command that runs the driver `driver` with `python` on the request at `request_path`, writing its
--- results to `results_path` (none when the case is debugged). -P: the driver's directory is no place modules
--- are found in; -B: no bytecode files are written.
---@param python string
---@param driver string
---@param request_path string
---@param results_path string?
---@return string[]
function M.command(python, driver, request_path, results_path)
  return M.with_stack { python, "-P", "-B", driver, request_path, results_path }
end

return M
