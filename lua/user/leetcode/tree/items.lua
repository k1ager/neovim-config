-- The rows of the LeetCode view in neo-tree: which problem goes in which group, in what order, the rows' texts and
-- the messages. Pure: it reads nothing itself, so drawing asks LeetCode nothing.
local M = {}

--- The groups, in the order they are drawn, which is also their precedence: a problem is drawn once, in the first
--- group it belongs to, except in Open, which has a row for every open problem (one open in two languages has
--- two, as leetcode.nvim allows). `expanded` is how a group is when it first appears.
M.GROUPS = {
  { key = "open", name = "Open", expanded = true },
  { key = "last", name = "Last session", expanded = true },
  { key = "progress", name = "In progress", expanded = true },
  { key = "solved", name = "Solved", expanded = false },
}

-- The one row at the top, which holds the rest: neo-tree draws a tree from one root, and expands its first row at
-- every draw (lua/neo-tree/ui/renderer.lua, collapse_all_nodes), which would undo a collapse of the first group.
local ROOT = { id = "root", name = "LeetCode" }
-- The columns neo-tree indents a row per level (its indent_size, which this config leaves at its default).
local INDENT = 2

local NO_LIST = "Titles and status come with the problem list: home page > Problems > List"
local UNREADABLE_LIST = "The problem list could not be read (%s): update it from the home page, Cache > Update"

---@class user.leetcode.tree.Known
---@field open user.leetcode.OpenProblem[] in tab order
---@field last user.leetcode.LastSession? the last-session record
---@field last_problem string? why the record could not be read
---@field files user.leetcode.SolutionFile[]
---@field list { by_slug: table<string, table> }? the problem-list cache
---@field list_problem string? why the cache could not be read (with neither, there is none)
---@field tab integer the tab page the view is in
---@field width integer how many columns a row may take

---@class user.leetcode.tree.Problem the `extra` of a problem's row
---@field slug string
---@field lang string the language it opens in
---@field title string?
---@field difficulty string?
---@field status string? from the problem list: "ac", "notac" or "todo"
---@field paid_only boolean?
---@field current boolean it is the problem of the tab the view is in
---@field bufnr integer? the solution's buffer, for an open problem
---@field winid integer? the solution's window, for an open problem

--- The id of the group `key`'s row.
---@param key string
---@return string
function M.group_id(key) return "group:" .. key end

-- `text` in lines of at most `width` columns, broken between words (a longer word gets a line of its own): a tree
-- window does not wrap.
local function wrap(text, width)
  local lines = {}
  for word in text:gmatch "%S+" do
    local joined = lines[#lines] and (lines[#lines] .. " " .. word)
    if joined and vim.api.nvim_strwidth(joined) <= width then
      lines[#lines] = joined
    else
      lines[#lines + 1] = word
    end
  end
  return lines
end

--- The rows of the view, as neo-tree's renderer takes them: one root row holding the messages about the problem
--- list and the groups, each group holding its problems' rows; and the ids of the groups drawn that start
--- expanded. An empty group is not drawn; the Last session group is when it has a message.
---@param known user.leetcode.tree.Known
---@return table[] items
---@return string[] expanded_at_first
function M.build(known)
  local messages = 0
  local function message_rows(text, width)
    return vim.tbl_map(function(line)
      messages = messages + 1
      return { id = "message:" .. messages, name = line, type = "message" }
    end, wrap(text, width))
  end

  local by_slug = known.list and known.list.by_slug or {}
  local newest = {} ---@type table<string, user.leetcode.SolutionFile>
  for _, file in ipairs(known.files) do
    if not newest[file.slug] or file.mtime > newest[file.slug].mtime then newest[file.slug] = file end
  end

  local rows = {} ---@type table<string, table[]>
  local seen = {}
  -- `facts`: what the source knows of the problem (slug and lang at least), the rest comes from the list or a file.
  -- A row's id is unique whatever a slug holds: an open problem's names its tab, any other's its slug, which is
  -- drawn once.
  local function add(group, facts)
    local open = group == "open"
    if seen[facts.slug] and not open then return end
    seen[facts.slug] = true
    local entry, file = by_slug[facts.slug] or {}, newest[facts.slug] or {}
    local id = facts.frontend_id or entry.frontend_id or file.frontend_id
    local title = facts.title or entry.title or facts.slug
    rows[group] = rows[group] or {}
    table.insert(rows[group], {
      id = open and ("problem:open:%d"):format(facts.tabpage) or ("problem:%s:%s"):format(group, facts.slug),
      name = id and ("%s. %s"):format(tostring(id), title) or title,
      type = "problem",
      extra = {
        slug = facts.slug,
        lang = facts.lang,
        title = facts.title or entry.title,
        difficulty = facts.difficulty or entry.difficulty,
        status = entry.status,
        paid_only = entry.paid_only,
        current = open and facts.tabpage == known.tab,
        bufnr = facts.bufnr,
        winid = facts.winid,
      },
    })
  end

  for _, problem in ipairs(known.open) do
    add("open", problem)
  end
  for _, problem in ipairs(known.last and known.last.problems or {}) do
    add("last", problem)
  end
  local files = vim.tbl_values(newest)
  table.sort(files, function(a, b)
    if a.mtime ~= b.mtime then return a.mtime > b.mtime end
    return a.name < b.name
  end)
  for _, file in ipairs(files) do
    local accepted = (by_slug[file.slug] or {}).status == "ac"
    add(accepted and "solved" or "progress", file)
  end

  local top, expanded = {}, {}
  if not known.list then
    local text = known.list_problem and UNREADABLE_LIST:format(known.list_problem) or NO_LIST
    vim.list_extend(top, message_rows(text, known.width - INDENT))
  end
  for _, group in ipairs(M.GROUPS) do
    local children = rows[group.key] or {}
    if group.key == "last" and known.last_problem then
      vim.list_extend(children, message_rows(known.last_problem, known.width - 2 * INDENT))
    end
    if #children > 0 then
      local id = M.group_id(group.key)
      top[#top + 1] = { id = id, name = group.name, type = "group", loaded = true, children = children }
      if group.expanded then expanded[#expanded + 1] = id end
    end
  end
  return { { id = ROOT.id, name = ROOT.name, type = "root", loaded = true, children = top } }, expanded
end

return M
