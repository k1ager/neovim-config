-- Which of the cookies found in a browser make a LeetCode session: LeetCode's cookie names, hosts and login page, and
-- pure functions over the rows that firefox_cookies.lua read. No files, no processes, no plugin.
local M = {}

-- The two cookies leetcode.nvim needs, and the only ones read.
M.NAMES = { "csrftoken", "LEETCODE_SESSION" }

-- The characters RFC 6265 allows in a cookie value (no control character, space, '"', ',', ';' or '\'), so a
-- value cannot break the Cookie header it is sent in. (']' comes first: anywhere else it would end the set.)
local COOKIE_VALUE = "^[\93-\126\33\35-\43\45-\58\60-\91]+$"
-- Where Firefox marks a row of a container tab; other origin attributes (partitioning) only make a row unusable.
local CONTAINER = "userContextId="

---@class user.leetcode.Found
---@field cookie string the Cookie header leetcode.nvim stores
---@field value string the session's value, to recognise it if LeetCode refuses it
---@field profile user.leetcode.Profile

--- The hosts LeetCode's cookies are set for: csrftoken on the host, LEETCODE_SESSION on the domain.
---@param domain string "com" or "cn"
---@return string[]
function M.hosts(domain) return { "leetcode." .. domain, ".leetcode." .. domain } end

---@param domain string
---@return string
function M.login_url(domain) return ("https://leetcode.%s/accounts/login/"):format(domain) end

-- The newest row called `name` outside any container that is unexpired at `now_ms` and not in `rejected`.
local function newest(rows, name, now_ms, rejected)
  local best
  for _, row in ipairs(rows) do
    if
      row.name == name
      and row.originAttributes == ""
      and row.expiry > now_ms
      and not rejected[row.value]
      and (not best or row.creationTime > best.creationTime)
    then
      best = row
    end
  end
  return best
end

--- The session to use from what was read: in one profile, its newest usable LEETCODE_SESSION with its newest
--- usable csrftoken; across profiles, the newest session. Rows of container tabs and partitioned rows are not
--- usable. When there is none, why: "container" (a usable session only in a container tab), "expired" (only an
--- expired one), "absent"; or "malformed" when the chosen values hold characters a cookie cannot have. For
--- "expired" and "malformed", also the profiles concerned: those whose session expired, or the chosen one.
---@param results { profile: user.leetcode.Profile, rows: user.leetcode.CookieRow[] }[]
---@param now_ms number
---@param rejected table<string, true> session values LeetCode refused
---@return user.leetcode.Found?
---@return "absent"|"expired"|"container"|"malformed"? why
---@return user.leetcode.Profile[]? where
function M.choose(results, now_ms, rejected)
  local best
  local live_default, live_container, expired_in = false, false, {}
  for _, result in ipairs(results) do
    local session = newest(result.rows, "LEETCODE_SESSION", now_ms, rejected)
    local csrf = newest(result.rows, "csrftoken", now_ms, {})
    if session and csrf and (not best or session.creationTime > best.session.creationTime) then
      best = { session = session, csrf = csrf, profile = result.profile }
    end
    local expired = false
    for _, row in ipairs(result.rows) do
      if row.name == "LEETCODE_SESSION" and not rejected[row.value] then
        local live = row.expiry > now_ms
        if row.originAttributes == "" then
          live_default = live_default or live
          expired = expired or not live
        elseif live and row.originAttributes:find(CONTAINER, 1, true) then
          live_container = true
        end
      end
    end
    if expired then expired_in[#expired_in + 1] = result.profile end
  end

  if best then
    if not (best.session.value:find(COOKIE_VALUE) and best.csrf.value:find(COOKIE_VALUE)) then
      return nil, "malformed", { best.profile }
    end
    return {
      cookie = ("csrftoken=%s; LEETCODE_SESSION=%s"):format(best.csrf.value, best.session.value),
      value = best.session.value,
      profile = best.profile,
    }
  end
  if live_container and not live_default then return nil, "container" end
  if #expired_in > 0 and not live_default then return nil, "expired", expired_in end
  return nil, "absent"
end

return M
