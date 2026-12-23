-- The last LeetCode session: the problems open when LeetCode was last left, and the menu's "Last Session" button
-- that reopens them. Only that button asks LeetCode for anything: each problem it reopens is fetched once,
-- synchronously; it stops at the first one that fails (each can block Neovim for seconds, and a refusal predicts
-- the next), and asks first when more than ASK_ABOVE would be fetched, as LeetCode's terms forbid bulk fetching.
--
-- The record, written whole or not at all, readable by the user only:
--   {"version":1,"problems":[{"slug":"two-sum","lang":"python3"}, ...],"current":"two-sum"}
-- the problems in tab order, each slug once and at most MAX_PROBLEMS of them, `current` the problem of the
-- current tab when it was taken, or of the tab before it. Leaving with no problem open keeps the record from
-- before. A record that cannot be read, is damaged or has another version is never replaced: every save and the
-- button say so, until the user deletes it.
local json_file = require "user.json_file"
local plugin = require "user.leetcode.plugin"

local M = {}

--- The record's file.
M.file = vim.fn.stdpath "state" .. "/leetcode/last_session.json"

--- How many problems the button fetches without asking first.
M.ASK_ABOVE = 5

--- The most problems a record holds: the button fetches each of them, one request after another. A file with more
--- is damaged.
M.MAX_PROBLEMS = 20

--- The largest record file read; a larger one is refused. A full record takes about a kilobyte.
M.MAX_BYTES = 64 * 1024

local VERSION = 1
local TITLE = "LeetCode last session"
local KEY = "l"
-- selene: allow(bad_string_escape)
local ICON = "\u{F02DA}" -- nf-md-history
local AUGROUP = "user_leetcode_last_session"
local augroup -- from on_enter to on_leave

local function notify(msg, level) vim.notify(msg, level or vim.log.levels.INFO, { title = TITLE }) end

local function count(n) return n == 1 and "1 problem" or ("%d problems"):format(n) end

---@class user.leetcode.LastSession
---@field version integer
---@field problems { slug: string, lang: string }[] in the order of their tabs
---@field current string? the slug of the problem that was current

local function damaged(what) return nil, ("%s is damaged (%s): delete it to start afresh"):format(M.file, what) end

--- The record, or nil: without a reason when there is none, with why (a text naming the file) when it cannot be
--- read, is no regular file, is larger than MAX_BYTES, is no record or has another version. Its slugs and
--- languages have the forms plugin.is_slug and plugin.is_language_name take (else it is damaged: they go into
--- messages and the view's rows), each slug once (the first in its order).
---@return user.leetcode.LastSession? record
---@return string? reason
function M.read()
  local text, unreadable = json_file.read_text(M.file, M.MAX_BYTES)
  if not text then return nil, unreadable end
  local decoded, data = pcall(vim.json.decode, text)
  if not decoded then return nil, ("%s is not JSON: delete it to start afresh"):format(M.file) end
  if type(data) ~= "table" or (next(data) ~= nil and vim.islist(data)) then return damaged "no JSON object" end
  if data.version == nil then return damaged "no version" end
  -- (the value is not quoted: it comes from the file)
  if data.version ~= VERSION then
    return nil, ("%s has another version, which this configuration does not read"):format(M.file)
  end
  if type(data.problems) ~= "table" or not vim.islist(data.problems) then return damaged "problems is no list" end
  if #data.problems > M.MAX_PROBLEMS then return damaged(("more than %d problems"):format(M.MAX_PROBLEMS)) end
  local problems, seen = {}, {}
  for i, problem in ipairs(data.problems) do
    if type(problem) ~= "table" or not plugin.is_slug(problem.slug) or not plugin.is_language_name(problem.lang) then
      return damaged(("problem %d lacks a slug or language of the expected form"):format(i))
    end
    if not seen[problem.slug] then
      seen[problem.slug] = true
      problems[#problems + 1] = { slug = problem.slug, lang = problem.lang }
    end
  end
  if data.current ~= nil and not plugin.is_slug(data.current) then return damaged "current is no slug" end
  return { version = VERSION, problems = problems, current = data.current }
end

-- The slug of the problem of the current tab, else of the tab before it, among the open problems `open`.
local function current_slug(open)
  local function slug_in(tabpage)
    local found = vim.iter(open):find(function(problem) return problem.tabpage == tabpage end)
    return found and found.slug
  end
  local here = slug_in(vim.api.nvim_get_current_tabpage())
  if here then return here end
  local previous = vim.fn.tabpagenr "#"
  if previous > 0 then return slug_in(vim.api.nvim_list_tabpages()[previous]) end
end

--- Takes the record of the problems open now: each problem once (a problem open in two languages in the language
--- of its first tab), the first MAX_PROBLEMS in tab order (the user is told when there were more). With none open
--- it keeps the record from before; it replaces no record it cannot read (the user is told), and tells when it
--- cannot write.
function M.save_open()
  local open, seen = {}, {}
  for _, problem in ipairs(plugin.open_problems()) do
    if not seen[problem.slug] then
      seen[problem.slug] = true
      open[#open + 1] = problem
    end
  end
  if #open == 0 then return end
  local _, unreadable = M.read()
  if unreadable then
    return notify(
      ("%s. The problems open now are not kept as the last LeetCode session."):format(unreadable),
      vim.log.levels.WARN
    )
  end
  local kept = vim.list_slice(open, 1, M.MAX_PROBLEMS)
  local record = {
    version = VERSION,
    problems = vim.tbl_map(function(problem) return { slug = problem.slug, lang = problem.lang } end, kept),
    current = current_slug(kept),
  }
  if not json_file.write(M.file, record, { private = true }) then
    return notify(("Could not write %s: the last LeetCode session is not kept"):format(M.file), vim.log.levels.WARN)
  end
  if #open > #kept then
    notify(
      ("%s were open: the last LeetCode session keeps the first %d, in tab order"):format(count(#open), #kept),
      vim.log.levels.WARN
    )
  end
end

-- The one message that ends a resume: how many of `total` reopened, which were refused, and where it stopped.
local function summary(total, reopened, refused, stop)
  local parts = { ("Reopened %d of %d."):format(reopened, total) }
  if #refused > 0 then parts[#parts + 1] = ("Not reopened: %s."):format(table.concat(refused, ", ")) end
  if stop then
    local rest = #stop.rest > 0 and ("; not tried: %s"):format(table.concat(stop.rest, ", ")) or ""
    parts[#parts + 1] = ("Stopped at %s: %s%s."):format(stop.slug, stop.reason, rest)
  end
  return table.concat(parts, " ")
end

--- The button: reopens the problems of the record, in its order (an open one is only gone to), then goes to the
--- one that was current. A problem that was refused without a request is passed over; the first that failed
--- after one, or that needs a language chosen in leetcode.nvim's picker, ends it. Sends nothing when signed out,
--- and nothing more than ASK_ABOVE problems without asking.
function M.resume()
  if not plugin.signed_in() then return notify("Sign in to LeetCode first", vim.log.levels.WARN) end
  local record, unreadable = M.read()
  if unreadable then return notify(unreadable, vim.log.levels.ERROR) end
  if not record or #record.problems == 0 then return notify "No last LeetCode session to resume" end
  local open = {}
  for _, problem in ipairs(plugin.open_problems()) do
    open[problem.slug] = true
  end
  local to_fetch = #vim.tbl_filter(function(problem) return not open[problem.slug] end, record.problems)
  if to_fetch > M.ASK_ABOVE then
    local question = ("Reopen %s? Each one is fetched from LeetCode."):format(count(to_fetch))
    if vim.fn.confirm(question, "&Yes\n&No", 2) ~= 1 then return end
  end
  -- (going to a problem that is open takes no time to tell of)
  if to_fetch > 0 then
    notify(("Reopening %s..."):format(count(to_fetch)))
    vim.cmd.redraw()
  end
  local reopened, refused, stop = 0, {}, nil
  for i, problem in ipairs(record.problems) do
    local outcome, reason = plugin.open_problem(problem.slug, problem.lang)
    if outcome == "opened" then
      reopened = reopened + 1
    elseif outcome == "refused" then
      refused[#refused + 1] = ("%s (%s)"):format(problem.slug, reason)
    else
      -- ("failed" comes only after a request: every refusal without one is "refused")
      local rest = vim.tbl_map(function(left) return left.slug end, vim.list_slice(record.problems, i + 1))
      stop = { slug = problem.slug, reason = reason, rest = rest }
      break
    end
  end
  -- (not after a stop: the picker, if that was it, waits in the current tab)
  local current = not stop
    and record.current
    and vim.iter(plugin.open_problems()):find(function(problem) return problem.slug == record.current end)
  if current then vim.api.nvim_set_current_win(current.winid) end
  local all = reopened == #record.problems
  notify(summary(#record.problems, reopened, refused, stop), all and vim.log.levels.INFO or vim.log.levels.WARN)
end

--- leetcode.nvim's `enter` hook: the record is taken from now on, as LeetCode is left and as Neovim quits; and the
--- menu gets the button. Asks LeetCode for nothing.
function M.on_enter()
  augroup = vim.api.nvim_create_augroup(AUGROUP, { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = augroup, callback = function() M.save_open() end })
  plugin.add_close_all_hook(M.save_open)
  plugin.add_button("menu", 2, { text = "Last Session", icon = ICON, key = KEY, on_press = M.resume })
end

--- leetcode.nvim's `leave` hook: no record is taken any more (the close-all hook has taken it already).
function M.on_leave()
  if augroup then vim.api.nvim_del_augroup_by_id(augroup) end
  augroup = nil
  plugin.remove_close_all_hook(M.save_open)
end

return M
