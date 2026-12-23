-- LeetCode inside Neovim. Loaded only by :Leet (not by `nvim leetcode.nvim`), leave with :Leet exit.
-- Its sign-in page has a button "Sign in (By Browser)" (b), and :Leet cookie browser does the same: either takes
-- the LeetCode session from LibreWolf's or Firefox's cookies, opening the login page when there is none
-- (lua/user/leetcode/). Nothing reads the browser unless asked. At each :Leet the plugin's cookie file is made
-- 0600. Python 3 is the language of new solutions, without an import block (the language tools learn LeetCode's
-- predefined names otherwise), a reopened accepted problem keeps your code, the description reads like the
-- website's, nothing is saved in AstroNvim's sessions while LeetCode runs, and :Leet exit returns to the tab :Leet
-- was run from, or to the dashboard, instead of quitting Neovim. In LeetCode's buffers <Leader>L holds its
-- actions and the keys of no use there are hidden; a solution is saved as its window closes. A failed request
-- gets an honest text that holds nothing LeetCode sent, never leaves the runner busy, and a submission is never
-- sent twice. The menu's "Last Session" (l) reopens the problems that were open when LeetCode or Neovim was last
-- left. In a LeetCode tab \ shows the Problems view in neo-tree (lua/user/leetcode/tree/), which closes with its
-- tab's problem or menu. A problem has its testcases and results in a panel under the code
-- (lua/user/leetcode/panel/), and its editorial, the community's solutions and your submissions where its
-- description is (lua/user/leetcode/pane/). The hooks below use parts of the plugin that are not its API: before
-- keeping an update of the plugin, run tests/run.sh with the tests lua/user/leetcode/plugin.lua names
-- (UPDATE_TESTS).

-- The config's parts that follow LeetCode, each a module with on_enter (after :Leet has started) and on_leave
-- (at :Leet exit, after the plugin has closed the problems). Leaving runs them in reverse. A new feature adds its
-- module here. (last_session takes its record before any of them leaves, in a hook before the plugin closes the
-- problems: its place among them does not matter.)
local PARTS = {
  -- (first, so that it leaves last: after exit.lua has gone to the tab to stay in)
  "user.leetcode.directory",
  "user.leetcode.sessions",
  "user.leetcode",
  "user.leetcode.python",
  "user.leetcode.keys",
  "user.leetcode.panel",
  "user.leetcode.localrun",
  "user.leetcode.localrun.debug",
  "user.leetcode.pane",
  "user.leetcode.solutions",
  "user.leetcode.exit",
  "user.leetcode.last_session",
  "user.leetcode.tree.view",
}

-- One hook per part: lists, not one function, so that the plugin runs each under its own pcall
-- (lua/leetcode/utils.lua, exec_hooks) and a part that fails does not stop the others.
local function each(event, names)
  return vim.tbl_map(function(name)
    return function() require(name)[event]() end
  end, names)
end

-- A problem has opened, or a language of it: its tab gets its directory, and it gets its testcase panel (before the
-- keys: they are then set in the panel's buffers too) and its keys. None failing costs the others; the plugin logs
-- what is raised.
local function on_problem_open(q)
  local failures = {}
  for _, step in ipairs {
    function() require("user.leetcode.directory").on_problem_open() end,
    function() require("user.leetcode.panel").on_problem_open(q) end,
    function() require("user.leetcode.keys").on_problem_open() end,
  } do
    local done, err = pcall(step)
    if not done then failures[#failures + 1] = tostring(err) end
  end
  if #failures > 0 then error(table.concat(failures, "; "), 0) end
end

-- The description and the plugin's other text, closer to the website: body text in the window's own colour (the
-- plugin's default is Conceal's grey), superscripts too, and "Example 1:", "Constraints:", "Input:" and
-- "Follow-up:" bold instead of coloured. Static values, so the plugin's own ColorScheme handler keeps them right;
-- bold and italic text get Normal's colour from the plugin.
local THEME = {
  normal = {},
  su = {},
  example = { bold = true },
  constraints = { bold = true },
  header = { bold = true },
  followup = { bold = true },
  -- inline code on a faint box, as on the website: colorschemes give ColorColumn a background. (In astrotheme it
  -- is CursorLine's, so the box would vanish on the cursor's line, but the description window has no cursorline.)
  code = { link = "ColorColumn" },
}

---@type LazySpec
return {
  {
    "kawre/leetcode.nvim",
    cmd = "Leet",
    dependencies = {
      "nvim-lua/plenary.nvim",
      "MunifTanjim/nui.nvim",
      "folke/snacks.nvim",
    },
    opts = function()
      return {
        lang = "python3",
        storage = { home = require("user.leetcode.buffers").home() },
        -- reopening an accepted problem keeps your code, as the website does
        editor = { reset_previous_code = false },
        -- no import block in new Python 3 solutions: lua/user/leetcode/python.lua tells the language tools about
        -- LeetCode's predefined names instead
        injector = { python3 = { imports = {} } },
        theme = THEME,
        picker = { provider = "snacks-picker" },
        -- without this, :Leet only works in an empty session started as `nvim leetcode.nvim`
        plugins = { non_standalone = true },
        hooks = {
          enter = each("on_enter", PARTS),
          leave = each("on_leave", vim.iter(PARTS):rev():totable()),
          -- one function, not a list: the plugin appends its own hooks for this event to a list it is given, at
          -- every call (lua/leetcode/utils.lua, get_hooks)
          question_enter = on_problem_open,
        },
      }
    end,
    config = function(_, opts)
      local plugin = require "user.leetcode.plugin"
      -- honest errors, no runner left busy, no submission sent twice; the texts name the keys for finishing a
      -- submission on the website. First: should a later step raise (after an update of the plugin), :Leet may
      -- still run, and must not run unguarded.
      local keys = require "user.leetcode.keys"
      plugin.guard_requests { copy = keys.lhs "yank", open = keys.lhs "open" }
      require("leetcode").setup(opts)
      -- :Leet always opens a tab of its own, so that :Leet exit returns instead of quitting Neovim
      plugin.never_standalone()
    end,
  },
  {
    "AstroNvim/astrocore",
    opts = function(_, opts)
      require("user.leetcode.sessions").guard(opts.autocmds.resession_auto_save)
      -- (for a start of leetcode.nvim that fails before its enter hooks: the guard is not on then, and the solutions
      -- directory stays the global one)
      table.insert(opts.sessions.ignore.dirs, require("user.leetcode.buffers").home())
      -- The Problems view and the debugger's windows go with their tab's problem or menu
      -- (lua/user/leetcode/localrun/anchor.lua says how). Made here, at startup, not as LeetCode starts: neo-tree
      -- makes its own WinClosed handler when it loads, and this one must run before it (autocommands run in the
      -- order they were made), or neo-tree would already have scheduled its close of the last window, which then
      -- closes whatever window is current (after :AstroReload, which makes them again, the view refuses to open).
      -- Outside LeetCode each returns after one check, loading nothing. (No `return` in the callbacks: a true
      -- result would delete the autocommand.)
      opts.autocmds[require("user.leetcode.localrun.anchor").AUGROUP] = {
        {
          event = "WinClosed",
          desc = "Close the LeetCode view with its problem or menu",
          callback = function(ev) require("user.leetcode.localrun.anchor").on_win_closed(tonumber(ev.match)) end,
        },
        {
          event = "QuitPre",
          desc = "Close the LeetCode view before its problem or menu",
          callback = function() require("user.leetcode.localrun.anchor").on_quit_pre() end,
        },
      }
    end,
  },
}
