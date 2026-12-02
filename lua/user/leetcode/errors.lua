-- The texts of failed LeetCode requests, which plugin.lua's request guards put in place of leetcode.nvim's: fixed
-- texts only, never a response body or header, a cookie, or plenary's error message (which can quote the request's
-- Cookie header). Bodies and headers are only searched for fixed markers. The guards run inside libuv callbacks
-- (plenary.curl calls back from a uv check handle), where Neovim's non-fast API raises E5560 and would leave the
-- runner busy, so this module is pure Lua: no vim.fn, no vim.g, no vim.api. What a text names for finishing on
-- the website comes in as data.
local M = {}

---@class user.leetcode.Website how to finish on the website, as the texts name it
---@field copy string what copies the solution's code
---@field open string what opens the problem's page

--- The code of an error without a curl exit code (curl's are never negative; plugin.verify reads an error without
--- any code as leetcode.nvim's refusal of the session).
M.START_FAILED_CODE = -1

M.START_FAILED = "leetcode.nvim could not start its request."
M.REQUEST_FAILED = "The request to LeetCode failed before it had an answer."
M.MAYBE_RECORDED =
  " The submission may still have been recorded: check Submissions on the website before submitting again."

local SIGN_IN = "Sign in again with :Leet cookie browser."

-- What curl's exit codes mean, in the words of the texts (curl's manual, "EXIT CODES").
local CURL_EXITS = {
  [6] = "no network, or its name did not resolve",
  [7] = "the connection was refused",
  [16] = "an HTTP/2 error",
  [28] = "no answer in time",
  [35] = "the TLS handshake failed",
  [52] = "the server closed the connection without answering",
  [56] = "the connection broke off",
  [60] = "its TLS certificate was not trusted",
  [92] = "an HTTP/2 stream error",
}

-- curl's exits that can happen after the request was sent, so that LeetCode may have acted on it.
local AFTER_SENDING = { [16] = true, [28] = true, [52] = true, [56] = true, [92] = true }

local function on_website(website)
  return ("use the website: %s copies the code, %s opens the problem."):format(website.copy, website.open)
end

-- How much of a body is searched for a marker: the pages they come from have them near the top (a page's title,
-- its first heading), and a body can be megabytes, all lowered and searched inside the libuv callback otherwise.
local MARKED_PREFIX = 65536

-- The header line of Cloudflare's challenge, lowered, as one anchored pattern. (A pattern that splits a line and
-- trims its value, such as "^([^:]+):%s*(.-)%s*$", takes time quadratic in a run of spaces, and curl passes
-- header lines of 100 KB.)
local CHALLENGE_HEADER = "^cf%-mitigated:%s*challenge%s*$"

-- The start of `body` that is searched for markers, lowered.
local function marked_part(body) return type(body) == "string" and body:sub(1, MARKED_PREFIX):lower() or "" end

local function holds(text, marker) return text:find(marker, 1, true) ~= nil end

local function has_header_line(headers, pattern)
  for _, line in ipairs(headers or {}) do
    if tostring(line):lower():find(pattern) then return true end
  end
  return false
end

--- The text for an answer with HTTP status `status` (>= 300).
---@param status integer
---@param headers string[]? plenary's "Name: value" lines
---@param body string?
---@param website user.leetcode.Website
---@return string
function M.classify(status, headers, body, website)
  if status == 401 then return "LeetCode did not accept the session (HTTP 401). " .. SIGN_IN end
  local page = marked_part(body)
  if status == 403 and (has_header_line(headers, CHALLENGE_HEADER) or holds(page, "just a moment")) then
    return "Cloudflare asked for a browser check (HTTP 403), which Neovim cannot pass; the session may be fine. Try again later, or "
      .. on_website(website)
  end
  if status == 403 and holds(page, "you have been blocked") then
    return "Cloudflare blocked the request (HTTP 403); signing in again does not change that. Try again later, or "
      .. on_website(website)
  end
  if status == 499 or (status == 403 and holds(page, "csrf verification failed")) then
    return ("LeetCode refused the request's CSRF token (HTTP %s). "):format(status) .. SIGN_IN
  end
  if status == 403 then
    return "LeetCode or Cloudflare refused the request (HTTP 403). If signing in again (:Leet cookie browser) does not help, "
      .. on_website(website)
  end
  if status == 429 then return "LeetCode asks to slow down (HTTP 429): wait a little before trying again." end
  -- (GraphQL's own words for a query that names what the schema does not have)
  if
    status == 400
    and (holds(page, "cannot query field") or holds(page, "unknown argument") or holds(page, "unknown type"))
  then
    return "LeetCode's API has changed (HTTP 400): a query of leetcode.nvim or of lua/user/leetcode/queries.lua needs updating."
  end
  if status >= 500 then return ("LeetCode had a server error (HTTP %s). Try again later."):format(status) end
  return ("LeetCode refused the request (HTTP %s)."):format(status)
end

--- The text for an answer leetcode.nvim could not read (a body that is no JSON, with a success status).
---@param status integer?
---@param website user.leetcode.Website
---@return string
function M.unreadable(status, website)
  return ("LeetCode's answer was not what leetcode.nvim expects (HTTP %s), maybe a Cloudflare page. Try again later, or use the website: %s opens the problem."):format(
    tostring(status),
    website.open
  )
end

--- The text for a run or submission LeetCode took and named no verdict for within `seconds`.
---@param seconds integer
---@param website user.leetcode.Website
---@return string
function M.no_verdict(seconds, website)
  return ("LeetCode gave no verdict within %d seconds, and is no longer asked for it. A submission may still be judged: %s opens the problem, whose Submissions show it."):format(
    seconds,
    website.open
  )
end

--- The text for a verdict leetcode.nvim could not read.
---@param website user.leetcode.Website
---@return string
function M.verdict_unreadable(website)
  return ("LeetCode's verdict was not what leetcode.nvim expects. A submission is recorded all the same: %s opens the problem, whose Submissions show it."):format(
    website.open
  )
end

--- The text for curl's failure with exit code `exit`.
---@param exit integer?
---@return string
function M.curl_failure(exit)
  local meaning = CURL_EXITS[exit]
  if meaning then return ("Could not reach LeetCode: %s (curl exit %s)."):format(meaning, exit) end
  return ("Could not reach LeetCode (curl exit %s)."):format(tostring(exit))
end

--- Whether a request that failed with HTTP status `status`, or with curl exit code `exit`, may still have reached
--- LeetCode and been acted on: a server error, or a curl failure that can come after sending.
---@param status integer?
---@param exit integer?
---@return boolean
function M.may_have_arrived(status, exit)
  return (type(status) == "number" and status >= 500) or AFTER_SENDING[exit] == true
end

return M
