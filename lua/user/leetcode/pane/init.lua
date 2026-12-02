-- The views of a problem beside its code: its submissions, its editorial and the community's solutions, shown
-- where the description is, one at a time, as the website shows Description, Editorial, Solutions and Submissions
-- in one pane. A view is a read-only scratch buffer put into the description's window
-- (lua/user/leetcode/plugin.lua, show_in_description), which the plugin closes with the problem, so nothing
-- here has a window of its own to clean up. This file shows a view, gives it the keys every view has, and puts
-- the description back; editorial.lua, submissions.lua and community.lua ask LeetCode and build the views.
-- Nothing is asked of LeetCode but on a key pressed for that thing. All text of LeetCode's goes into buffer
-- lines only: the winbar holds fixed words. This file is required by buffers.lua for FILETYPE alone: it requires
-- its parts inside functions.
local M = {}

--- The filetype of a view's buffer: one of its own, so that nothing made for Markdown or for a language acts on
--- it (no filetype plugin, no language server, no keys of a filetype).
M.FILETYPE = "leetcode_reader"

local NS = vim.api.nvim_create_namespace "user_leetcode_pane"

---@class user.leetcode.pane.Key
---@field [1] fun() what it does
---@field desc string

---@class user.leetcode.pane.View
---@field key string what it shows ("submissions", "submission:1234"): an answer redraws only a view of its key
---@field id "editorial"|"solutions"|"submissions" the tab it belongs to
---@field item boolean? it is below its tab's first page (a submission, a solution, a diff)
---@field title string? its first line: words of ours
---@field hint string? the keys, shown dim above the lines: words of ours
---@field lines string[]
---@field marks user.leetcode.pane.Mark[]? rows from 0, within `lines`
---@field markdown boolean? `lines` are Markdown
---@field parser string? `lines` are code in this tree-sitter language
---@field winbar string? fixed words in place of the tabs
---@field row integer? the line of `lines` (from 1) the cursor is put on
---@field wrap_shift integer? the column a line's wrapped rest starts in
---@field keys table<string, user.leetcode.pane.Key>? its own keys, by left-hand side
---@field back fun()? what <BS> does; without it <BS> shows the description
---@field reload fun()? what R does
---@field website fun()? what o does
---@field decorate fun(buf: integer, offset: integer)? more marks; `offset` is the row of the first of `lines`
---@field shown fun(win: integer, buf: integer)? called once the view is in its window
---@field on_hide fun()? called before another buffer takes its place
---@field failing_input string[]|false|nil a submission's view: the input it failed at, false without one

---@class user.leetcode.pane.Shown
---@field view user.leetcode.pane.View
---@field buf integer
---@field offset integer the row (from 0) of the view's first line of `lines`

local shown = {} ---@type table<integer, user.leetcode.pane.Shown> by tab page

local TABS = {
  { id = "description", label = "Description" },
  { id = "editorial", label = "Editorial" },
  { id = "solutions", label = "Solutions" },
  { id = "submissions", label = "Submissions" },
}

local function plugin() return require "user.leetcode.plugin" end

--- Says `text`, words of ours, as a warning or at `level`.
---@param text string
---@param level integer?
function M.tell(text, level) vim.notify("LeetCode: " .. text, level or vim.log.levels.WARN) end

--- The problem open in `tabpage`, as plugin.open_problems gives it, or nil.
---@param tabpage integer
---@return user.leetcode.OpenProblem?
function M.problem_in(tabpage)
  return vim.iter(plugin().open_problems()):find(function(open) return open.tabpage == tabpage end)
end

--- The problem open in the current tab; nil, after saying so, in a tab without one.
---@return user.leetcode.OpenProblem?
function M.problem()
  local problem = M.problem_in(vim.api.nvim_get_current_tabpage())
  if not problem then M.tell "no problem is open in this tab." end
  return problem
end

--- Asks LeetCode with `operation` of lua/user/leetcode/queries.lua, whose `request` gets the arguments after
--- `on_done`, as its `read` does after the answer. `on_done` is called once with the model, or with nil and
--- words of ours that say why there is none.
---@param operation { request: function, read: function, partial: boolean? }
---@param on_done fun(model: table?, reason: string?)
function M.ask(operation, on_done, ...)
  local count, args = select("#", ...), { ... }
  local query, variables = operation.request(...)
  plugin().graphql(query, variables, function(data, reason)
    if not data then return on_done(nil, reason) end
    local model, field = operation.read(data, unpack(args, 1, count))
    if not model then
      -- (the field's path is of our own names for it)
      return on_done(nil, ("LeetCode sent an answer of an unexpected shape (%s)."):format(field))
    end
    on_done(model)
  end, operation.partial)
end

--- What `tabpage`'s left window shows of ours, while it shows it.
---@param tabpage integer
---@return user.leetcode.pane.Shown?
function M.shown(tabpage)
  local now = shown[tabpage]
  if not now then return nil end
  local win = vim.api.nvim_tabpage_is_valid(tabpage) and plugin().description_window(tabpage)
  if win and vim.api.nvim_buf_is_valid(now.buf) and vim.api.nvim_win_get_buf(win) == now.buf then return now end
  shown[tabpage] = nil
  return nil
end

-- The line of the view's own lines (from 1) the cursor of its window is on.
---@param tabpage integer
---@return integer?
function M.row(tabpage)
  local now = M.shown(tabpage)
  if not now then return nil end
  return vim.api.nvim_win_get_cursor(plugin().description_window(tabpage))[1] - now.offset
end

-- The tabs, the one of `id` lit: fixed words only (a winbar evaluates what stands in it).
local function winbar(id)
  local parts = {}
  for _, tab in ipairs(TABS) do
    parts[#parts + 1] = ("%%#%s# %s "):format(tab.id == id and "TabLineSel" or "TabLine", tab.label)
  end
  return table.concat(parts) .. "%#TabLineFill#"
end

-- The web address under the cursor of the current window: the target of the link the cursor is in, or a bare
-- address.
local function address_under_cursor()
  local line, col = vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2] + 1
  local from = 1
  while true do
    local first, last, target = line:find("%[[^%]]*%]%(<?([^)%s>]*)>?%)", from)
    if not first then break end
    if col >= first and col <= last then return target end
    from = last + 1
  end
  for first, address, after in line:gmatch "()(%a[%w+.%-]*://[^%s<>)%]]+)()" do
    if col >= first and col < after then return address end
  end
end

local function hide(tabpage)
  local now = shown[tabpage]
  shown[tabpage] = nil
  if now and now.view.on_hide then now.view.on_hide() end
end

--- Puts the description back into its window in `tabpage` (the current tab without it).
---@param tabpage integer?
function M.show_description(tabpage)
  tabpage = tabpage or vim.api.nvim_get_current_tabpage()
  hide(tabpage)
  if plugin().description_window(tabpage) then plugin().show_description(tabpage) end
end

-- The keys every view has, and the view's own.
local function keys_of(view)
  local keys = {
    q = { function() M.show_description() end, desc = "Back to the description" },
    ["<BS>"] = {
      view.back or function() M.show_description() end,
      desc = view.back and "Back" or "Back to the description",
    },
    -- (in every view, in place of Neovim's own gx: only an http or https address is opened)
    gx = {
      function()
        local address = address_under_cursor()
        if not address then return M.tell "no link under the cursor." end
        require("user.leetcode.pages").open_link(address)
      end,
      desc = "Open the link under the cursor",
    },
  }
  if view.reload then keys.R = { view.reload, desc = "Load again from LeetCode" } end
  if view.website then keys.o = { view.website, desc = "Open this page in the browser" } end
  return vim.tbl_extend("force", keys, view.keys or {})
end

-- A buffer that holds `view`: no file, read-only, wiped once no window shows it.
local function buffer_of(view)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  -- (before any line: no line of LeetCode's is an option for Neovim)
  vim.bo[buf].modeline = false
  vim.bo[buf].undolevels = -1
  vim.b[buf].completion = false
  vim.b[buf].snacks_indent = false
  local head = {}
  if view.title then head[#head + 1] = view.title end
  -- (the keys stand on an empty line as virtual text: no text of the buffer, which a Markdown view would read
  -- as Markdown, and wrapped with the window as text is)
  if view.hint then head[#head + 1] = "" end
  if #head > 0 then head[#head + 1] = "" end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.list_extend(vim.list_slice(head), view.lines))
  vim.bo[buf].modifiable = false
  if view.title then
    vim.api.nvim_buf_set_extmark(buf, NS, 0, 0, { end_row = 1, hl_group = "Title", priority = 200 })
  end
  if view.hint then
    vim.api.nvim_buf_set_extmark(buf, NS, view.title and 1 or 0, 0, {
      virt_text = { { view.hint, "Comment" } },
      virt_text_pos = "inline",
    })
  end
  for _, mark in ipairs(view.marks or {}) do
    local to_end = mark.end_col == -1
    vim.api.nvim_buf_set_extmark(buf, NS, mark.row + #head, mark.col, {
      end_row = to_end and mark.row + #head + 1 or mark.row + #head,
      end_col = to_end and 0 or mark.end_col,
      strict = false,
      hl_group = mark.group,
      priority = mark.over and 200 or 100,
    })
  end
  if view.decorate then view.decorate(buf, #head) end
  -- (before the buffer is shown: AstroNvim maps q to :close in a buffer without a file that has no q of its own)
  local maps = {}
  for lhs, key in pairs(keys_of(view)) do
    maps[lhs] = { key[1], desc = key.desc, nowait = true }
  end
  require("astrocore").set_mappings({ n = maps }, { buffer = buf })
  return buf, #head
end

--- Shows `view` in the left window of `tabpage`, in place of what is there; with `focus` the cursor goes to it.
--- The description's window is opened when it is hidden, for which `tabpage` must be the current tab.
---@param tabpage integer
---@param view user.leetcode.pane.View
---@param focus boolean?
function M.show(tabpage, view, focus)
  hide(tabpage)
  local buf, offset = buffer_of(view)
  local win = plugin().show_in_description(tabpage, buf)
  if not win then
    vim.api.nvim_buf_delete(buf, { force = true })
    return
  end
  vim.api.nvim_win_call(win, function()
    -- With the window current: heirline's handler of FileType sets the winbar of the current window.
    vim.bo[buf].filetype = M.FILETYPE
    -- After the filetype: AstroNvim stops tree-sitter on FileType for a filetype without a parser.
    local parser = view.markdown and "markdown" or view.parser
    if parser then pcall(vim.treesitter.start, buf, parser) end
  end)
  for name, value in pairs {
    breakindent = true,
    breakindentopt = view.wrap_shift and ("shift:%d"):format(view.wrap_shift) or "",
    conceallevel = view.markdown and 2 or 0,
    -- (the line the cursor is on shows a link's target, before it is opened)
    concealcursor = "",
    cursorline = not view.markdown and view.title ~= nil,
    winbar = view.winbar or winbar(view.id),
  } do
    vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
  end
  local last = vim.api.nvim_buf_line_count(buf)
  vim.api.nvim_win_set_cursor(win, { math.min(math.max((view.row or 1) + offset, 1), last), 0 })
  shown[tabpage] = { view = view, buf = buf, offset = offset }
  if focus then vim.api.nvim_set_current_win(win) end
  if view.shown then view.shown(win, buf) end
end

--- Shows `view` in the left window of `tabpage` when that still shows a view of the same key (the answer to a
--- request has arrived), the cursor staying on its line unless the view names one. Returns whether it did.
---@param tabpage integer
---@param view user.leetcode.pane.View
---@return boolean
function M.refresh(tabpage, view)
  local now = M.shown(tabpage)
  if not now or now.view.key ~= view.key then return false end
  if not view.row then view.row = M.row(tabpage) end
  M.show(tabpage, view, false)
  return true
end

local CONTROLLERS = {
  editorial = "user.leetcode.pane.editorial",
  solutions = "user.leetcode.pane.community",
  submissions = "user.leetcode.pane.submissions",
}

--- The view `id` ("editorial", "solutions" or "submissions") of the current tab's problem, in the left window,
--- with the cursor in it; or the description again when that view's first page is what is shown.
---@param id string
function M.open(id)
  local controller = require(assert(CONTROLLERS[id], id))
  local problem = M.problem()
  if not problem then return end
  local now = M.shown(problem.tabpage)
  if now and now.view.id == id and not now.view.item then return M.show_description() end
  controller.open(problem)
end

--- <Leader>Lu in a submission's view: the input it failed at becomes a testcase. Returns false in any other
--- window, where the key is the testcase panel's own.
---@return boolean handled
function M.use_failing_input()
  local tabpage = vim.api.nvim_get_current_tabpage()
  local now = M.shown(tabpage)
  local here = now and vim.api.nvim_get_current_win() == plugin().description_window(tabpage)
  if not here or now.view.failing_input == nil then return false end
  if now.view.failing_input then
    require("user.leetcode.panel").add_input(now.view.failing_input)
  else
    M.tell "this submission has no failing input."
  end
  return true
end

--- <Leader>Ld and <Leader>LD: with a view shown the description comes back; else the plugin's own toggle of
--- the description, or with `stats` of its statistics.
---@param stats boolean?
function M.description(stats)
  local tabpage = vim.api.nvim_get_current_tabpage()
  local viewing = M.shown(tabpage) ~= nil
  if viewing then M.show_description() end
  if stats then
    vim.cmd "Leet desc stats"
  elseif not viewing then
    vim.cmd "Leet desc"
  end
end

--- leetcode.nvim's `enter` hook.
function M.on_enter() end

--- leetcode.nvim's `leave` hook: forgets what was shown and what was loaded. The views' buffers go with their
--- windows, which the plugin has closed.
function M.on_leave()
  shown = {}
  for _, name in pairs(CONTROLLERS) do
    if package.loaded[name] then package.loaded[name].reset() end
  end
  if package.loaded["user.leetcode.pane.article"] then package.loaded["user.leetcode.pane.article"].reset() end
end

return M
