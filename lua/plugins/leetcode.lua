-- LeetCode inside Neovim (kawre/leetcode.nvim), loaded only by :Leet and left with :Leet exit. Sets up Python 3
-- solutions without an import block, the look of the description, the guards on the plugin's requests, and PARTS: the
-- sign-in from the browser's cookies, the <Leader>L keys, the testcase panel under the code, runs and debugging on
-- this machine, the editorial, solutions and submissions in the description's window, a working directory that only
-- LeetCode's tabs have, solutions saved as they close, the last session, and the Problems view.
-- The hooks use parts of the plugin that are not its API: before keeping an update of the plugin, run tests/run.sh
-- with the tests lua/user/leetcode/plugin.lua names (UPDATE_TESTS).

-- The config's parts that follow LeetCode, each a module with on_enter (after :Leet has started) and on_leave (at
-- :Leet exit, after the plugin has closed the problems). Leaving runs them in reverse.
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

-- A problem has opened, or a language of it. The panel comes before the keys, which are then set in its buffers too.
-- None failing costs the others; the plugin logs what is raised.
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
-- plugin's default is Conceal's grey), and labels bold instead of coloured. Static values, so the plugin's own
-- ColorScheme handler keeps them right; bold and italic text get Normal's colour from the plugin.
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
      -- First: should a later step raise (after an update of the plugin), :Leet may still run, and must not run
      -- unguarded. The texts of failed requests name the keys for finishing on the website.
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
      -- The Problems view and the debugger's windows go with their tab's problem or menu. Made here, at startup:
      -- neo-tree makes its own WinClosed handler when it loads, and this one must run before it (autocommands run in
      -- the order they were made), or neo-tree closes whatever window is current. Outside LeetCode each loads
      -- nothing. (No `return` in the callbacks: a true result would delete the autocommand.)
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
