-- The names LeetCode's Python 3 predefines inside the whole configuration (lua/user/leetcode/python.lua, prelude.py):
-- the files written into the solutions directory, and what the real basedpyright and ruff report there.
--   bash tests/run.sh leetcode_python
-- Run it after changing those files or the Python language server settings, and after an update of basedpyright,
-- ruff or leetcode.nvim (prelude.py follows its import block).

local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local harness = dofile(here .. "/harness.lua")
harness.whole_config()
local ok = harness.ok
local stub = dofile(here .. "/leetcode_stub.lua")
-- (this test writes into leetcode.nvim's solutions directory, in Neovim's data directory)
stub.refuse_outside_run_sh "leetcode_python"
local api = vim.api

local notes = {}
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(msg, level) notes[#notes + 1] = { msg = msg, level = level } end
local function wait_for(what, cond, ms) assert(vim.wait(ms or 60000, cond, 50), "timed out waiting for " .. what) end
local function read(path) return table.concat(vim.fn.readfile(path, "b"), "\n") end
local function mtime(path) return assert(vim.uv.fs_stat(path)).mtime.sec end

local HEADER = "# Written by the Neovim config (lua/user/leetcode/python.lua); changes here are overwritten at :Leet."

-- A solution that uses LeetCode's predefined names without importing them, and one name that is undefined. Its
-- import of os is unused: ruff's report of that shows that ruff has read the file.
local SOLUTION = {
  "import os",
  "",
  "# @leet start",
  "class Solution:",
  "    def solve(self, nums: List[int], head: Optional[ListNode], root: Optional[TreeNode]) -> int:",
  "        heap: List[int] = []",
  "        heapq.heappush(heap, 1)",
  "        heappush(heap, 2)",
  "        counts = defaultdict(int)",
  "        queue = deque(nums)",
  "        divisor = gcd(4, 6)",
  "        power = pow(2, 10, 7)",
  "        counter = collections.Counter(nums)",
  "        root_of = math.isqrt(10)",
  "        twin = copy.deepcopy(nums)",
  "        pick = random.randint(1, 2)",
  "        best = inf",
  "        total = len(queue) + counts[0] + divisor + power + root_of + len(counter) + len(twin) + pick + int(best)",
  "        return total + not_defined_anywhere",
  "# @leet end",
}
local UNUSED_IMPORT_LINE, UNDEFINED_LINE = 0, 18 -- 0-based
local PREDEFINED = {
  "List",
  "Optional",
  "ListNode",
  "TreeNode",
  "heapq",
  "heappush",
  "defaultdict",
  "deque",
  "gcd",
  "collections",
  "math",
  "copy",
  "random",
  "inf",
}

local run, err = xpcall(function()
  local python = require "user.leetcode.python"
  local home = require("user.leetcode.buffers").home()
  vim.fn.mkdir(home, "p")
  local module, stubs, ruff_toml = home .. "/leetcode_prelude.py", home .. "/__builtins__.pyi", home .. "/.ruff.toml"
  local files = { module, stubs, ruff_toml }

  ---------------------------------------------------------------------------------------- the files
  local prelude = vim.api.nvim_get_runtime_file("lua/user/leetcode/prelude.py", false)
  ok(
    "prelude.py is found on 'runtimepath', in this tree",
    #prelude == 1 and vim.startswith(prelude[1], vim.fn.stdpath "config" .. "/"),
    vim.inspect(prelude)
  )
  -- (read from the plugin's directory: requiring it would load leetcode.nvim)
  local plugin_imports =
    dofile(require("lazy.core.config").plugins["leetcode.nvim"].dir .. "/lua/leetcode/config/imports.lua").python3
  local prelude_imports = vim.tbl_filter(
    function(line) return line:match "^from " or line:match "^import " end,
    vim.fn.readfile(prelude[1])
  )
  ok(
    "prelude.py imports what leetcode.nvim's import block for Python 3 does, in its order",
    vim.deep_equal(prelude_imports, plugin_imports),
    vim.inspect { prelude = prelude_imports, plugin = plugin_imports }
  )
  local MODULE_TEXT = HEADER .. "\n" .. read(prelude[1])
  python.on_enter()
  ok("leetcode_prelude.py is the header and prelude.py", read(module) == MODULE_TEXT, read(module))
  ok(
    "__builtins__.pyi takes its names",
    read(stubs) == HEADER .. "\nfrom leetcode_prelude import *\n" and #notes == 0,
    read(stubs)
  )
  ok(".ruff.toml turns off F821", read(ruff_toml) == HEADER .. '\n[lint]\nignore = ["F821"]\n', read(ruff_toml))
  for _, path in ipairs(files) do
    vim.uv.fs_utime(path, 1000, 1000)
  end
  python.on_enter()
  ok(
    "files that are as they should be are not written again",
    vim.iter(files):all(function(path) return mtime(path) == 1000 end)
  )
  vim.fn.writefile({ HEADER, "from typing import List" }, module)
  python.on_enter()
  ok("an older file of this config's is replaced", read(module) == MODULE_TEXT)
  local stubs_text = read(stubs)
  vim.fn.writefile({ "# my own stubs" }, stubs)
  python.on_enter()
  ok("a file this config did not write is left alone", read(stubs) == "# my own stubs\n", read(stubs))
  ok(
    "and the user is told",
    #notes == 1
      and notes[1].level == vim.log.levels.WARN
      and notes[1].msg:find(stubs .. " was not written by this config", 1, true),
    vim.inspect(notes)
  )
  vim.fn.delete(stubs)
  python.on_enter()
  ok("a missing file is written", read(stubs) == stubs_text)
  vim.fn.writefile({ "# Written by the Neovim config, in the words of an older version", "x = 1" }, module)
  python.on_enter()
  ok("a file of this config's with an older header is replaced", read(module) == MODULE_TEXT, read(module))

  --- The notifications that `fn` gives.
  local function told_by(fn)
    local before = #notes
    fn()
    return vim.tbl_map(function(note) return note.msg end, vim.list_slice(notes, before + 1))
  end
  --- What is left of the files python.lua writes through: anything beside them named after one of them.
  local function leftovers()
    local found = {}
    for name in vim.fs.dir(home) do
      for _, path in ipairs(files) do
        if vim.startswith(name, vim.fs.basename(path) .. ".") then found[#found + 1] = name end
      end
    end
    return found
  end

  local unreadable = "# Written by the Neovim config, and unreadable"
  vim.fn.writefile({ unreadable }, ruff_toml)
  assert(vim.uv.fs_chmod(ruff_toml, 0))
  local told = told_by(python.on_enter)
  assert(vim.uv.fs_chmod(ruff_toml, 420))
  ok("a file that cannot be read is left alone", read(ruff_toml) == unreadable .. "\n", read(ruff_toml))
  ok(
    "and the user is told",
    #told == 1 and stub.has(told[1], ruff_toml .. " cannot be read, so it is left as it is"),
    vim.inspect(told)
  )
  python.on_enter()

  -- a symbolic link at each of the files, to a file and to nothing, is left alone and not written through; the
  -- file it points to looks like an older one of this config's, which would be replaced
  local elsewhere = vim.fn.stdpath "data" .. "/elsewhere"
  vim.fn.mkdir(elsewhere, "p")
  local older = { HEADER, "older" }
  for _, path in ipairs(files) do
    local name = vim.fs.basename(path)
    local present, absent = elsewhere .. "/present" .. name, elsewhere .. "/absent" .. name
    vim.fn.writefile(older, present)
    for _, target in ipairs { present, absent } do
      vim.fn.delete(path)
      assert(vim.uv.fs_symlink(target, path))
      told = told_by(python.on_enter)
      ok(
        ("a link at %s to %s is left alone, and its target as it was"):format(name, target),
        vim.uv.fs_readlink(path) == target
          and read(present) == table.concat(older, "\n") .. "\n"
          and vim.uv.fs_lstat(absent) == nil,
        vim.inspect { vim.uv.fs_readlink(path), read(present), vim.uv.fs_lstat(absent) }
      )
      ok(
        ("and the user is told of %s"):format(name),
        #told == 1 and stub.has(told[1], path .. " is a symbolic link, so it is left as it is"),
        vim.inspect(told)
      )
    end
    vim.fn.delete(path)
  end
  python.on_enter()
  ok("the files are written again", read(module) == MODULE_TEXT and read(stubs) == stubs_text)

  -- a write that fails
  local rename = vim.uv.fs_rename
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_rename = function() return nil, "EIO: stand-in rename" end
  vim.fn.delete(stubs)
  local wrote, write_err = pcall(python.on_enter)
  vim.uv.fs_rename = rename
  ok(
    "a write that fails raises, naming the file and why",
    not wrote and stub.has(write_err, stubs) and stub.has(write_err, "EIO: stand-in rename"),
    write_err
  )
  ok("and leaves nothing behind", vim.uv.fs_lstat(stubs) == nil and #leftovers() == 0, vim.inspect(leftovers()))
  python.on_enter()
  ok("no file is left beside the files", #leftovers() == 0, vim.inspect(leftovers()))

  ----------------------------------------------------------------------------------- the servers
  local control = vim.fn.stdpath "data" .. "/control"
  vim.fn.mkdir(control, "p")
  --- Opens a copy of SOLUTION in `dir` and waits for both servers to attach; its buffer.
  local function open_solution(dir)
    local path = dir .. "/1.two-sum.py"
    vim.fn.writefile(SOLUTION, path)
    vim.cmd.edit(path)
    local buf = api.nvim_get_current_buf()
    -- AstroNvim loads the language server plugins with the first file, after its FileType; vim.lsp.enable then
    -- replays FileType for the buffers there are, but only once Neovim has started (v:vim_did_enter), which comes
    -- after the -c commands this test runs in. So the test does that.
    wait_for(
      "the language server plugins",
      function() return vim.lsp.is_enabled "basedpyright" and vim.lsp.is_enabled "ruff" end
    )
    if #vim.lsp.get_clients { bufnr = buf } == 0 then vim.cmd "doautocmd nvim.lsp.enable FileType" end
    wait_for(
      "basedpyright and ruff in " .. dir,
      function()
        return #vim.lsp.get_clients { bufnr = buf, name = "basedpyright" } == 1
          and #vim.lsp.get_clients { bufnr = buf, name = "ruff" } == 1
      end
    )
    return buf
  end
  --- The diagnostics of `buf` from `source` ("basedpyright" or "Ruff") with `code`, on line `lnum` when given.
  local function reported(buf, source, code, lnum)
    return vim.tbl_filter(
      function(d) return d.source == source and d.code == code and (lnum == nil or d.lnum == lnum) end,
      vim.diagnostic.get(buf)
    )
  end
  local function described(buf)
    return vim.inspect(
      vim.tbl_map(function(d) return { d.lnum, d.severity, d.source, d.code, d.message } end, vim.diagnostic.get(buf))
    )
  end
  --- The diagnostics of `buf` that name `name` (in basedpyright's quotes or ruff's backticks).
  local function naming(buf, name)
    return vim.tbl_filter(
      function(d) return d.message:find('"' .. name .. '"', 1, true) or d.message:find("`" .. name .. "`", 1, true) end,
      vim.diagnostic.get(buf)
    )
  end

  -- Without the files: both servers report LeetCode's names, which shows the checks below can fail.
  local control_buf = open_solution(control)
  wait_for(
    "both servers' reports in the control directory",
    function()
      return #reported(control_buf, "basedpyright", "reportUndefinedVariable") > 0
        and #reported(control_buf, "Ruff", "F821") > 0
        and #reported(control_buf, "Ruff", "F401", UNUSED_IMPORT_LINE) > 0
    end
  )
  vim.wait(1000)
  local unreported = vim.tbl_filter(function(name)
    return not vim.iter(naming(control_buf, name)):any(function(d) return d.source == "basedpyright" end)
  end, PREDEFINED)
  ok(
    "without the files, basedpyright reports every one of LeetCode's names",
    #unreported == 0,
    table.concat(unreported, " ") .. "\n" .. described(control_buf)
  )

  -- With them
  local buf = open_solution(home)
  wait_for(
    "both servers' reports in the solutions directory",
    function()
      return #reported(buf, "basedpyright", "reportUndefinedVariable", UNDEFINED_LINE) > 0
        and #reported(buf, "Ruff", "F401", UNUSED_IMPORT_LINE) > 0
    end
  )
  vim.wait(1000)
  local basedpyright = vim.lsp.get_clients({ bufnr = buf, name = "basedpyright" })[1]
  ok(
    "basedpyright has no workspace there: it finds the stubs by the file's directory",
    basedpyright.root_dir == nil,
    basedpyright.root_dir
  )
  local named = vim.iter(PREDEFINED):map(function(name) return naming(buf, name) end):flatten():totable()
  ok("no diagnostic names one of LeetCode's names", #named == 0, described(buf))
  local errors = vim.diagnostic.get(buf, { severity = vim.diagnostic.severity.ERROR })
  ok(
    "the one error is basedpyright's, on the undefined name",
    #errors == 1
      and errors[1].lnum == UNDEFINED_LINE
      and errors[1].source == "basedpyright"
      and errors[1].message:find('"not_defined_anywhere" is not defined', 1, true),
    described(buf)
  )
  ok("ruff reports no undefined name there", #reported(buf, "Ruff", "F821") == 0, described(buf))

  for _, client in ipairs(vim.lsp.get_clients()) do
    client:stop()
  end
  wait_for("the servers to stop", function() return #vim.lsp.get_clients() == 0 end, 10000)
end, debug.traceback)

harness.finish(run, err)
