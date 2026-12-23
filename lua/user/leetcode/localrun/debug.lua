-- <Leader>LX: debugs one testcase of a problem's Python 3 solution, with nvim-dap and debugpy. The program is the
-- driver of local runs, told by a request file which case to run; it is no code of the user's to the debugger, so
-- stepping stays in the solution and an exception stops at the solution's line. What the case gave is printed in the
-- REPL tab as the program ends. F5 in a solution offers the same configurations (register).
-- lua/plugins/dap.lua requires this file whenever the debugger loads: it requires its parts inside functions.
local M = {}

--- The configurations' type: an adapter of its own, whose defaults are for these sessions alone.
M.TYPE = "leetcode_python"

local augroup, request_dir -- from on_enter to on_leave
local requests = 0 -- how many request files were written
-- The panels that made room for the debugger's window.
local hidden = setmetatable({}, { __mode = "k" }) ---@type table<user.leetcode.panel.Console, boolean>

local function collecting() return require "user.leetcode.localrun.collect" end
local function panel() return require "user.leetcode.panel" end

-- The sessions of this module, in `tab` or everywhere.
local function sessions(tab)
  local dap = package.loaded["dap"]
  if not dap then return {} end
  return vim.tbl_filter(function(session)
    local config = session.config
    return config.type == M.TYPE and (not tab or config.leetcode.tabpage == tab)
  end, vim.tbl_values(dap.sessions()))
end

--- Whether a testcase of the problem in `tab` is being debugged.
---@param tab integer
---@return boolean
function M.has_session(tab) return #sessions(tab) > 0 end

--- Whether `win` is a window of the debugger's (nvim-dap-view marks its own).
---@param win integer
---@return boolean
function M.is_window(win) return (vim.w[win].dapview_win or vim.w[win].dapview_win_term) == true end

--- Ends the debug sessions of the problem in `tab` and closes the debugger's windows there.
---@param tab integer
function M.close(tab)
  for _, session in ipairs(sessions(tab)) do
    local dap = require "dap"
    dap.set_session(session)
    dap.terminate()
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(win) and M.is_window(win) then
      if win == require("dap-view.state").winnr then
        -- (its own close keeps its state right)
        require("dap-view").close(true)
      else
        vim.api.nvim_win_close(win, true)
      end
    end
  end
end

local function close_all()
  for _, problem in ipairs(require("user.leetcode.plugin").open_problems()) do
    M.close(problem.tabpage)
  end
end

local function config_of(console, case)
  local tabpage = vim.api.nvim_win_get_tabpage(console.problem.winid)
  return {
    type = M.TYPE,
    request = "launch",
    name = ("LeetCode: debug case %d"):format(case),
    leetcode = { tabpage = tabpage, case = case },
    console = "internalConsole",
    justMyCode = true,
  }
end

-- Writes the request of the case `config` names, from the solution and the cases as they are now, and completes
-- `config` with it. Returns false after saying why the case cannot be debugged.
local function complete(config)
  local tell = collecting().tell
  local wanted = config.leetcode
  local console = vim.api.nvim_tabpage_is_valid(wanted.tabpage) and panel().of(wanted.tabpage)
  if not console or not augroup then
    tell "the problem is not open any more."
    return false
  end
  local python = collecting().python()
  if not python then
    tell "there is no python3 on $PATH."
    return false
  end
  local collected = collecting().collect(console, wanted.case)
  if not collected then return false end

  local request = require "user.leetcode.localrun.request"
  if not request_dir then
    request_dir = vim.fn.tempname()
    assert(vim.uv.fs_mkdir(request_dir, tonumber("700", 8)))
  end
  requests = requests + 1
  local path = vim.fs.joinpath(request_dir, ("request-%d.json"):format(requests))
  request.write(path, request.build(collected.job))

  local driver = collecting().driver()
  config.program, config.args = driver, { path }
  config.python, config.pythonArgs = { python }, { "-P", "-B" }
  config.cwd = request_dir
  -- (nvim-dap-python reads .env of Neovim's working directory otherwise; there is none here)
  config.envFile = vim.fs.joinpath(request_dir, ".env")
  config.rules = { { path = driver, include = false }, { path = collected.job.prelude, include = false } }
  return true
end

-- The adapter: nvim-dap-python's, once the request is written. nvim-dap calls this at every launch, a restart's too,
-- which so debugs the solution as it is then. The adapter starts in the requests' directory: Python looks for the
-- debugger's own modules in the directory it starts in first, which would be the current tab's, any project's. The
-- solution inherits its stack.
local function adapter(on_adapter, config)
  local python = require("dap").adapters.python
  if type(python) ~= "function" then
    return collecting().tell "the Python debugger (debugpy) is not set up: see :Mason."
  end
  if not complete(config) then return end
  python(function(resolved)
    local command = { resolved.command, unpack(resolved.args or {}) }
    command = require("user.leetcode.localrun.request").with_stack(command)
    resolved.command, resolved.args = command[1], vim.list_slice(command, 2)
    resolved.options = vim.tbl_extend("force", resolved.options or {}, { cwd = request_dir })
    on_adapter(resolved)
  end, config)
end

--- Teaches nvim-dap to debug testcases: called as nvim-dap is set up.
---@param dap table nvim-dap
function M.register(dap)
  dap.adapters[M.TYPE] = adapter
  -- An exception that leaves the solution stops the session, though the driver catches it. Set as the default debugpy
  -- names in its capabilities: nvim-dap-view sends the defaults named there again, over dap.defaults.
  dap.listeners.before.initialize["user.leetcode"] = function(session, _, capabilities)
    if session.config.type ~= M.TYPE then return end
    for _, filter in ipairs(capabilities and capabilities.exceptionBreakpointFilters or {}) do
      if filter.filter == "userUnhandled" then filter.default = true end
    end
  end
  -- (what is printed can have LeetCode's text in it: the case's strings, the expected output)
  dap.listeners.before.event_output["user.leetcode"] = function(session, body)
    if session.config.type ~= M.TYPE then return end
    body.output = require("user.leetcode.untrusted").show_invisible(body.output)
  end
  -- (the solution's window takes no other buffer, and the user may be in another tab)
  dap.defaults[M.TYPE].switchbuf = "usetab"
  dap.providers.configs["user.leetcode"] = function(buf)
    if not augroup then return {} end
    local console, count = collecting().offered(buf)
    local configs = {}
    for case = 1, count do
      configs[case] = config_of(console, case)
    end
    return configs
  end
end

--- Debugs the case on screen in the panel `console`.
---@param console user.leetcode.panel.Console
function M.start(console)
  local dap = require "dap"
  if #sessions() > 0 then
    return collecting().tell "a testcase is being debugged: <Leader>dQ ends that, <Leader>dr starts it again."
  end
  local case = console:case_on_screen()
  if not case then return collecting().tell "the case of this result is not among the testcases any more." end
  vim.api.nvim_set_current_win(console.problem.winid)
  dap.run(config_of(console, case))
end

-- Hides the panel of a problem whose tab has the debugger's window, and shows it again once that is closed.
local function make_room()
  if not package.loaded["dap-view"] then return end
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    local console = panel().of(tab)
    if console then
      local debugging = vim.iter(vim.api.nvim_tabpage_list_wins(tab)):any(M.is_window)
      if debugging and not hidden[console] and console:shown() then
        console:hide()
        hidden[console] = true
      elseif not debugging and hidden[console] then
        hidden[console] = nil
        console:show(false)
      end
    end
  end
end

--- leetcode.nvim's `enter` hook.
function M.on_enter()
  augroup = vim.api.nvim_create_augroup("user_leetcode_debug", { clear = true })
  vim.api.nvim_create_autocmd({ "WinNew", "WinClosed" }, {
    group = augroup,
    -- (nvim-dap-view marks its window after it has opened it)
    callback = vim.schedule_wrap(function()
      if augroup then make_room() end
    end),
  })
  require("user.leetcode.plugin").add_close_all_hook(close_all)
end

--- leetcode.nvim's `leave` hook.
function M.on_leave()
  require("user.leetcode.plugin").remove_close_all_hook(close_all)
  if augroup then vim.api.nvim_del_augroup_by_id(augroup) end
  if request_dir then vim.fn.delete(request_dir, "rf") end
  augroup, request_dir = nil, nil
end

return M
