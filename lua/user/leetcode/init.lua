-- Signs in to LeetCode with the session LibreWolf or Firefox holds, instead of a pasted cookie: the button
-- "Sign in (By Browser)" and :Leet cookie browser. Nothing runs on its own: the browser is read only when the user
-- asks. No message ever holds a cookie value.
local cookies = require "user.leetcode.firefox_cookies"
local plugin = require "user.leetcode.plugin"
local session = require "user.leetcode.session"

local M = {}

-- How often the cookies are read while the user signs in, how long that may take (a captcha, a second factor),
-- and how long LeetCode may take to check a session.
M._timing = { poll_ms = 2000, wait_ms = 180000, check_ms = 20000 } -- for tests

local TITLE = "LeetCode sign-in"
local COMMAND = "browser" -- :Leet cookie browser
local KEY = "b"
-- selene: allow(bad_string_escape)
local ICON = "\u{F059F}" -- nf-md-web
local HOW_TO_STOP = ("press %s on the sign-in page or run :Leet cookie %s again to stop"):format(KEY, COMMAND)
local HOW_TO_RETRY = ("start again (%s on the sign-in page, or :Leet cookie %s)"):format(KEY, COMMAND)
local USE_COOKIE = ("Use %s."):format(plugin.COOKIE_BUTTON)
-- What stands in an error's text for a cookie value.
local HIDDEN = "<cookie value>"

local function notify(msg, level) vim.notify(msg, level or vim.log.levels.INFO, { title = TITLE }) end

local function duration(ms)
  if ms % 60000 == 0 then return ("%d minute%s"):format(ms / 60000, ms == 60000 and "" or "s") end
  return ("%g s"):format(ms / 1000)
end

local function profile_name(profile) return ("%s (profile %s)"):format(profile.browser, profile.name) end

local function profile_names(profiles) return table.concat(vim.tbl_map(profile_name, profiles), " or ") end

-- Why no session was taken from the browser, by `session.choose`'s answer and the profiles it names.
local NOT_FOUND = {
  absent = function(results)
    local profiles = vim.tbl_map(function(result) return result.profile end, results)
    return ("%s has no LeetCode session."):format(profile_names(profiles))
  end,
  expired = function(_, where) return ("The LeetCode session in %s has expired."):format(profile_names(where)) end,
  container = function() return "LeetCode is signed in only in a container tab, which Neovim does not use." end,
}

---@class user.leetcode.Attempt
---@field handled table<string, true> every cookie value and Cookie string this attempt has read or built
---@field rejected table<string, true> session values LeetCode refused in this attempt
---@field was_signed_in boolean whether leetcode.nvim held a session when this attempt (or its wait) began
---@field polling boolean the login page was opened: looks repeat until `deadline`
---@field deadline integer? vim.uv.now() at which the wait ends
---@field checking boolean LeetCode is checking a session
---@field timer uv.uv_timer_t? the next look
---@field seen string[] problems met while polling, for the timeout's message
---@field done boolean

local active ---@type user.leetcode.Attempt? the attempt that runs: one at a time

local function stop_timer(timer)
  if timer and not timer:is_closing() then
    timer:stop()
    timer:close()
  end
end

local function after(ms, fn)
  local timer = assert(vim.uv.new_timer())
  timer:start(
    ms,
    0,
    vim.schedule_wrap(function()
      if not timer:is_closing() then timer:close() end
      fn()
    end)
  )
  return timer
end

local function end_attempt(attempt)
  attempt.done = true
  stop_timer(attempt.timer)
  if active == attempt then active = nil end
end

local function fail(attempt, msg)
  end_attempt(attempt)
  notify(msg, vim.log.levels.ERROR)
end

-- `text` with every value `attempt` has handled replaced by HIDDEN: an error raised while a cookie was in play
-- can quote it (plenary's does). Longest first, so that no piece of the Cookie string outlives its values.
local function scrub(attempt, text)
  local values = vim.tbl_filter(function(value) return value ~= "" end, vim.tbl_keys(attempt.handled))
  table.sort(values, function(a, b) return #a > #b end)
  for _, value in ipairs(values) do
    text = text:gsub(vim.pesc(value), HIDDEN)
  end
  return text
end

local function traceback(err) return debug.traceback(tostring(err), 2) end

--- `fn` as a callback of `attempt`: does nothing once the attempt has ended, and ends it when `fn` raises, with
--- the error and its traceback (scrubbed: a traceback names places in the code, never values).
local function guarded(attempt, fn)
  return function(...)
    if attempt.done then return end
    local ran, trace = xpcall(fn, traceback, ...)
    if not ran then
      -- (ended before the message is made: the attempt must not outlive a raise, whatever happens next)
      end_attempt(attempt)
      notify(
        ("Signing in from the browser failed on an unexpected error. %s\n%s"):format(USE_COOKIE, scrub(attempt, trace)),
        vim.log.levels.ERROR
      )
    end
  end
end

local function note(attempt, problems)
  for _, problem in ipairs(problems) do
    if not vim.tbl_contains(attempt.seen, problem) then attempt.seen[#attempt.seen + 1] = problem end
  end
end

local look -- (each step below can lead to another look)

local function wait_next(attempt)
  attempt.timer = after(
    M._timing.poll_ms,
    guarded(attempt, function()
      attempt.timer = nil
      if not attempt.was_signed_in and plugin.signed_in() then return end_attempt(attempt) end
      if vim.uv.now() >= attempt.deadline then
        local seen = #attempt.seen > 0 and ("\nNot read:\n" .. table.concat(attempt.seen, "\n")) or ""
        return fail(
          attempt,
          ("No LeetCode sign-in appeared in the browser's cookies within %s. Sign in in a normal window (not private, not a container tab) and %s, or use %s.%s"):format(
            duration(M._timing.wait_ms),
            HOW_TO_RETRY,
            plugin.COOKIE_BUTTON,
            seen
          )
        )
      end
      look(attempt)
    end)
  )
end

local function wait_for_login(attempt, reason)
  attempt.polling = true
  attempt.deadline = vim.uv.now() + M._timing.wait_ms
  local url = session.login_url(plugin.domain())
  local how = ("Neovim looks every %s for %s; %s."):format(
    duration(M._timing.poll_ms),
    duration(M._timing.wait_ms),
    HOW_TO_STOP
  )
  local _, err = vim.ui.open(url)
  if err then
    notify(
      ("%s The login page did not open: %s. Open %s yourself; %s"):format(reason, err, url, how),
      vim.log.levels.ERROR
    )
  else
    notify(
      ("%s Sign in on the page that just opened, in a normal window (a private window keeps its cookies off disk). %s"):format(
        reason,
        how
      )
    )
  end
  wait_next(attempt)
end

-- What the user is told when LeetCode gave no verdict on the session: `answer` and the rest of plugin.verify's.
local function no_verdict(answer, reason, status)
  if answer == "timeout" then
    -- (plenary's request goes on, and leetcode.nvim handles its answer whenever it comes)
    return ("LeetCode did not answer within %s. Should it answer later, leetcode.nvim still acts on that: a refusal deletes the stored session, an acceptance signs in."):format(
      duration(M._timing.check_ms)
    )
  end
  -- (a reason is one of lua/user/leetcode/errors.lua's sentences, which name the status themselves)
  if reason then return ("LeetCode could not check the session: %s"):format(reason) end
  return ("LeetCode could not check the session%s."):format(status and (" (HTTP %d)"):format(status) or "")
end

local function check(attempt, found)
  attempt.handled[found.cookie] = true
  local from = profile_name(found.profile)
  local problem = plugin.store(found.cookie)
  if problem then
    return fail(attempt, ("Could not store the session from %s: %s. %s"):format(from, problem, USE_COOKIE))
  end
  attempt.checking = true
  plugin.verify(
    M._timing.check_ms,
    guarded(attempt, function(answer, reason, status)
      attempt.checking = false
      if answer == "ok" then
        -- (a paste while LeetCode checked has replaced the file, and opens the menu itself)
        if not plugin.holds(found.cookie) then
          end_attempt(attempt)
          return notify(
            ("The session from %s was not used: leetcode.nvim's cookie was replaced while LeetCode checked it."):format(
              from
            ),
            vim.log.levels.WARN
          )
        end
        -- (named, so that a session of another account than the one meant is noticed)
        local name = plugin.user_name()
        end_attempt(attempt)
        plugin.start_session()
        notify(("Signed in to LeetCode as %s with the session from %s."):format(name, from))
      elseif answer == "refused" then
        -- (the plugin has forgotten the session: a signed-in page would be wrong now)
        plugin.show_signin()
        local refusal = ("LeetCode refused the %s: %s."):format(
          next(attempt.rejected) and "new session as well" or ("session from " .. from),
          reason
        )
        if attempt.polling then return fail(attempt, ("%s %s"):format(refusal, USE_COOKIE)) end
        attempt.rejected[found.value] = true
        attempt.was_signed_in = false
        wait_for_login(attempt, refusal)
      else
        fail(
          attempt,
          ("%s The session is stored and :Leet checks it again at its next start; to try now, %s, or use %s."):format(
            no_verdict(answer, reason, status),
            HOW_TO_RETRY,
            plugin.COOKIE_BUTTON
          )
        )
      end
    end)
  )
end

-- Reads every profile, one after another; `on_done(results, problems)` with those that could be read.
local function read_all(attempt, profiles, on_done)
  local want = { names = session.NAMES, hosts = session.hosts(plugin.domain()) }
  local results, problems = {}, {}
  local function read_from(i)
    local profile = profiles[i]
    if not profile then return on_done(results, problems) end
    cookies.read(
      profile,
      want,
      guarded(attempt, function(rows, problem)
        if rows then
          for _, row in ipairs(rows) do
            attempt.handled[row.value] = true
          end
          results[#results + 1] = { profile = profile, rows = rows }
        else
          problems[#problems + 1] = ("%s: %s"):format(profile_name(profile), problem)
        end
        read_from(i + 1)
      end)
    )
  end
  read_from(1)
end

look = function(attempt)
  local profiles, unlisted = cookies.profiles()
  if #profiles == 0 then
    if attempt.polling then
      note(attempt, unlisted)
      return wait_next(attempt)
    end
    local also = #unlisted > 0 and ("\nNot read:\n" .. table.concat(unlisted, "\n")) or ""
    return fail(
      attempt,
      ("No LibreWolf or Firefox profile with a cookie database in %s. %s%s"):format(
        table.concat(cookies.roots(), ", "),
        USE_COOKIE,
        also
      )
    )
  end
  read_all(attempt, profiles, function(results, problems)
    vim.list_extend(problems, unlisted)
    -- (a paste while the cookies were read)
    if not attempt.was_signed_in and plugin.signed_in() then return end_attempt(attempt) end
    if #results == 0 then
      if attempt.polling then
        note(attempt, problems)
        return wait_next(attempt)
      end
      return fail(
        attempt,
        ("Could not read the browser's cookies:\n%s\n%s"):format(table.concat(problems, "\n"), USE_COOKIE)
      )
    end
    local found, why, where = session.choose(results, os.time() * 1000, attempt.rejected)
    if found then return check(attempt, found) end
    if why == "malformed" then
      return fail(
        attempt,
        ("The LeetCode cookie in %s has characters a cookie cannot have. %s"):format(
          profile_names(assert(where)),
          USE_COOKIE
        )
      )
    end
    if attempt.polling then
      note(attempt, problems)
      return wait_next(attempt)
    end
    if #problems > 0 then notify("Not read:\n" .. table.concat(problems, "\n"), vim.log.levels.WARN) end
    wait_for_login(attempt, NOT_FOUND[why](results, where))
  end)
end

--- The button and :Leet cookie browser: starts an attempt to sign in with the browser's session, or stops the
--- one that runs (but not while LeetCode checks a session: that ends by itself).
function M.sign_in()
  if active then
    if active.checking then
      return notify(("LeetCode is still checking the session (at most %s)."):format(duration(M._timing.check_ms)))
    end
    end_attempt(active)
    return notify "Stopped waiting for the LeetCode sign-in."
  end
  if not cookies.can_read() then
    return notify(
      ("Signing in from the browser needs the sqlite3 program: install it, or use %s."):format(plugin.COOKIE_BUTTON),
      vim.log.levels.ERROR
    )
  end
  -- Each look stores at most one session, so looks this far apart keep the plugin's cache right (plugin.lua).
  assert(M._timing.poll_ms >= plugin.MIN_STORE_INTERVAL_MS, "poll_ms is below plugin.MIN_STORE_INTERVAL_MS")
  local attempt = {
    handled = {},
    rejected = {},
    was_signed_in = plugin.signed_in(),
    polling = false,
    checking = false,
    seen = {},
  }
  active = attempt
  guarded(attempt, look)(attempt)
end

--- leetcode.nvim's `enter` hook (each :Leet): adds the button and :Leet cookie browser, and narrows a pasted
--- cookie's file to the user. Reads no cookies.
function M.on_enter()
  plugin.add_cookie_command(COMMAND, M.sign_in)
  plugin.add_button("signin", 1, { text = "Sign in (By Browser)", icon = ICON, key = KEY, on_press = M.sign_in })
  -- (last: a file that cannot be narrowed raises, and must not cost the user the button and the command)
  plugin.protect_cookie_file()
end

--- leetcode.nvim's `leave` hook (:Leet exit): stops the attempt that runs, without a message.
function M.on_leave()
  if active then end_attempt(active) end
end

return M
