-- The neo-tree source "Problems", the LeetCode view (\ in a LeetCode tab: view.lua). Drawing reads local files only
-- (the open problems, the last-session record, the solution files' names and the problem-list cache): it asks
-- LeetCode nothing. neo-tree's modules are required inside functions only: lua/plugins/neo-tree.lua requires this
-- module (add_to) while neo-tree loads.
local get_icon = require("astroui").get_icon
local items = require "user.leetcode.tree.items"
local plugin = require "user.leetcode.plugin"

local M = {
  name = "leetcode",
  display_name = get_icon("List", 1, true) .. "Problems",
}

-- The view's window has no source selector (Files, Bufs and Git would take it elsewhere): its name instead.
local WINBAR = " " .. M.display_name

local OUTSIDE = "The Problems view works in LeetCode's tabs (:Leet)"

-- The view's keys, spelled as neo-tree's defaults spell them so that they replace those (neo-tree compares keys as
-- written). Every other key neo-tree, AstroNvim or lua/plugins/neo-tree.lua maps is off in the view (add_to).
local KEYS = {
  ["<cr>"] = { "open", desc = "Go to the problem, or open it" },
  ["<2-LeftMouse>"] = { "open", desc = "Go to the problem, or open it" },
  -- AstroNvim's commands, which call this source's open and toggle_node
  l = { "child_or_open", desc = "Expand, or go to the problem, or open it" },
  h = { "parent_or_close", desc = "Collapse, or go to the group" },
  ["<Leader>x"] = { "close_problem", desc = "Close problem" },
  R = { "refresh", desc = "Refresh" },
  ["?"] = { "show_help", desc = "Help" },
  q = { "close_window", desc = "Close the view" },
  ["<esc>"] = { "cancel", desc = "Cancel" },
  -- unmapped, <Tab> is <C-i>, and neo-tree's next_source would show Files, the selector's first source
  ["<Tab>"] = { "nothing", desc = "Nothing: the view has no other source" },
  ["<S-Tab>"] = { "nothing", desc = "Nothing: the view has no other source" },
}

M.default_config = {
  renderers = {
    root = { { "indent" }, { "name" } },
    -- (a group has no file, so no Git colour)
    group = {
      { "indent", with_expanders = true },
      { "name", highlight = "NeoTreeDirectoryName", use_git_status_colors = false },
    },
    problem = { { "indent" }, { "marker" }, { "status" }, { "language" }, { "title" } },
    message = { { "indent", with_markers = false }, { "name", highlight = "NeoTreeMessage" } },
  },
}

-- How many columns a row of the view may take.
local function width(state)
  local renderer, utils = require "neo-tree.ui.renderer", require "neo-tree.utils"
  if renderer.window_exists(state) then return utils.get_inner_win_width(state.winid) end
  return utils.resolve_width(state.window.width)
end

-- What the rows are made of, for the view of the tab `state` belongs to. Local files only.
---@return user.leetcode.tree.Known
local function known(state)
  local last, last_problem = require("user.leetcode.last_session").read()
  local list, list_problem = plugin.problem_list()
  return {
    open = plugin.open_problems(),
    last = last,
    last_problem = last_problem,
    files = plugin.solution_files(),
    list = list,
    list_problem = list_problem,
    tab = state.tabid,
    width = width(state),
  }
end

--- neo-tree's entry point for drawing the view: draws it in its tab, from local files only, and calls `callback`
--- once drawn (neo-tree's "show" hands the focus back in it). Outside a LeetCode tab it shows only a message.
---@param state neotree.State
---@param callback function?
function M.navigate(state, _, _, callback)
  -- (neo-tree's refresh passes over a state without a path)
  state.path = require("user.leetcode.buffers").home()
  local rows, expanded = { { id = "message:outside", name = OUTSIDE, type = "message" } }, {}
  if plugin.tab_kind(state.tabid) then
    rows, expanded = items.build(known(state))
  end
  -- neo-tree expands these at every draw: only the groups that are new, so that a collapsed one stays so
  state.default_expanded_nodes = vim.tbl_filter(
    function(id) return not (state.tree and state.tree:get_node(id)) end,
    expanded
  )
  local renderer = require "neo-tree.ui.renderer"
  renderer.show_nodes(rows, state, nil, callback)
  if renderer.window_exists(state) then vim.wo[state.winid].winbar = WINBAR end
end

-- The view's state in the current tab, while its window is there.
local function shown_state()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.b[vim.api.nvim_win_get_buf(win)].neo_tree_source == M.name then
      return require("neo-tree.sources.manager").get_state_for_window(win)
    end
  end
end

local redraw_pending = false

--- Draws the current tab's view again, if it is there, on the next turn of the loop: buffers are entered and
--- windows closed in the middle of other work (leetcode.nvim opening a problem, or forgetting one in a callback it
--- schedules as its window closes), and several come at once. The views of other tabs are drawn as their tab is
--- entered.
function M.redraw_soon()
  if redraw_pending then return end
  redraw_pending = true
  vim.schedule(function()
    redraw_pending = false
    local state = shown_state()
    if state and plugin.tab_kind(0) then require("neo-tree.sources.manager").navigate(state) end
  end)
end

--- neo-tree's setup of the source: the view is drawn again whenever a buffer is entered in its tab, as problems
--- open and close.
function M.setup()
  local events = require "neo-tree.events"
  require("neo-tree.sources.manager").subscribe(M.name, { event = events.VIM_BUFFER_ENTER, handler = M.redraw_soon })
end

--- Adds the source to neo-tree's options `opts` (lazy.nvim's, after every other part of the configuration has set
--- them): among the sources, not in the selector, with every key off but its own. Only a source's own mappings
--- replace the global ones (neo-tree's setup merges the global ones over a source's defaults).
---@param opts table
function M.add_to(opts)
  local defaults = require "neo-tree.defaults"
  opts.sources = opts.sources or vim.deepcopy(defaults.sources)
  table.insert(opts.sources, "user.leetcode.tree")
  local mappings = {}
  for _, taken in ipairs { defaults.window.mappings, vim.tbl_get(opts, "window", "mappings") or {} } do
    for lhs in pairs(taken) do
      mappings[lhs] = false
    end
  end
  for lhs, command in pairs(KEYS) do
    mappings[lhs] = command
  end
  opts[M.name] = vim.tbl_deep_extend("force", opts[M.name] or {}, { window = { mappings = mappings } })
end

return M
