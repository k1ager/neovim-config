-- <Leader>Lx: runs a problem's Python 3 solution on this machine against the panel's testcases, and shows what came
-- of it in the Test Result tab. Nothing is sent to LeetCode. driver.py does the running, in a process group of its
-- own: the solution runs with the user's rights, so what keeps a bad one in check is that the whole group can be
-- killed, by the key, by a limit, as the problem closes and as Neovim quits.
local M = {}

-- The most that is read of the driver's results, and the most it may print besides.
local MAX_BYTES = 1024 * 1024

local function collecting() return require "user.leetcode.localrun.collect" end
local function request() return require "user.leetcode.localrun.request" end
local function report() return require "user.leetcode.localrun.report" end

-- The first MAX_BYTES bytes of the open file `fd`, which it closes, and whether there are more.
local function read(fd)
  local text = assert(vim.uv.fs_read(fd, MAX_BYTES + 1, 0))
  vim.uv.fs_close(fd)
  return text:sub(1, MAX_BYTES), #text > MAX_BYTES
end

-- Starts the driver on `job` in the new directory `dir`. Calls `on_end` once, when it has ended and every process it
-- left in its group is dead. Returns what ends it early, for one of the reasons of user.leetcode.localrun.End.
local function start(python, job, dir, on_end)
  local request_path, results_path = vim.fs.joinpath(dir, "request.json"), vim.fs.joinpath(dir, "results.jsonl")
  request().write(request_path, request().build(job))
  -- (made and kept open here: by its name the solution can put a pipe in its place, which would hold Neovim up)
  local results = assert(vim.uv.fs_open(results_path, "wx+", tonumber("600", 8)))

  local process, timer
  local printed, bytes, stopped, over = {}, 0, nil, false
  local function kill_group() vim.uv.kill(-process.pid, "sigkill") end
  local function stop(why)
    if over or stopped then return end
    stopped = why
    kill_group()
    -- (else a process that left the group keeps the pipes, and with them this run, open)
    process:close()
  end
  -- (stdout too: a solution can write past the driver's capture of `print`, as os.write and a child process do)
  local function keep(_, data)
    if not data then return end
    bytes = bytes + #data
    if bytes > MAX_BYTES then return stop "output" end
    printed[#printed + 1] = data
  end

  local command = request().command(python, collecting().driver(), request_path, results_path)
  local options = { cwd = dir, detach = true, stdout = keep, stderr = keep }
  local spawned, started = pcall(vim.system, command, options, function(result)
    over = true
    kill_group()
    timer:close()
    local written, more = read(results)
    on_end(written, {
      stopped = stopped,
      unread = more,
      code = result.code,
      signal = result.signal,
      stderr = table.concat(printed),
    })
  end)
  if not spawned then
    vim.uv.fs_close(results)
    error(started, 0)
  end
  process = started
  timer = assert(vim.uv.new_timer())
  timer:start(request().run_seconds(#job.cases) * 1000, 0, function() stop "time" end)
  return stop
end

--- Runs every testcase of `console`'s problem on this machine; while such a run is going, stops it.
---@param console user.leetcode.panel.Console
function M.run(console)
  if console.local_run then return console.local_run.stop() end
  local tell, keys = collecting().tell, require "user.leetcode.keys"
  if console.pending then return tell "a run or submission is still waiting for LeetCode's verdict." end
  local python = collecting().python()
  if not python then return tell "there is no python3 on $PATH." end
  local collected = collecting().collect(console)
  if not collected then return end

  local job = collected.job
  local dir = vim.fn.tempname()
  assert(vim.uv.fs_mkdir(dir, tonumber("700", 8)))
  local on_quit
  local run = {}
  local on_end = vim.schedule_wrap(function(written, ended)
    vim.api.nvim_del_autocmd(on_quit)
    vim.fn.delete(dir, "rf")
    -- (the problem has closed: the panel let go of the run)
    if console.local_run ~= run then return end
    console.local_run = nil
    local model, summary = report().model(report().records(written), {
      job = job,
      labelled = console.shape.lines ~= nil,
      many_answers = collected.many_answers,
      run_key = keys.lhs "run",
      ended = ended,
    })
    console:set_model(model)
    if not vim.tbl_contains(vim.api.nvim_tabpage_list_wins(0), console.problem.winid) then
      vim.notify(("Local run of %s: %s."):format(vim.fs.basename(job.solution), summary))
    end
  end)
  local started, stop = pcall(start, python, job, dir, on_end)
  if not started then
    vim.fn.delete(dir, "rf")
    error(stop, 0)
  end
  run.stop = function() stop "user" end
  on_quit = vim.api.nvim_create_autocmd("VimLeavePre", {
    desc = "End the local run of a LeetCode solution",
    callback = function()
      stop "user"
      vim.fn.delete(dir, "rf")
    end,
  })
  console.local_run = run
  console:show_result(report().running(#job.cases, keys.lhs "local_run"))
end

--- leetcode.nvim's `enter` hook: from now on the outputs LeetCode expects are remembered, for local runs to compare
--- with.
function M.on_enter()
  require("user.leetcode.panel").on_expected_output(require("user.leetcode.localrun.expected").remember)
end

--- leetcode.nvim's `leave` hook. A run that is going ends with its problem.
function M.on_leave() require("user.leetcode.panel").on_expected_output(nil) end

return M
