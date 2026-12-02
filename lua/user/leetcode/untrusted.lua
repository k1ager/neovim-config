-- Text that LeetCode sent (verdicts, outputs, articles, names), made fit to show in a buffer: characters that are
-- invisible or reorder the text around them are spelled out, and a text is cut to a size. The one list of such
-- characters for every LeetCode view. Such text goes into buffer lines only, never into a winbar, a statusline, a
-- notification or a command. Pure Lua: it loads in a Neovim without the configuration.
local bit = require "bit"

local M = {}

-- Bidirectional controls (U+200E, U+200F, U+202A-U+202E, U+2066-U+2069) and zero-width characters (U+200B-U+200D,
-- U+2060, U+FEFF), as patterns of their UTF-8 bytes. Two texts that differ only in one of them would look the
-- same; a bidirectional control can show text in another order than it has.
local INVISIBLE = {
  "\226\128[\139-\143\170-\174]",
  "\226\129[\160\166-\169]",
  "\239\187\191",
}

-- "<U+XXXX>" for the three-byte UTF-8 sequence `bytes`.
local function spelled_out(bytes)
  local b1, b2, b3 = bytes:byte(1, 3)
  local code = bit.bor(bit.lshift(bit.band(b1, 0x0F), 12), bit.lshift(bit.band(b2, 0x3F), 6), bit.band(b3, 0x3F))
  return ("<U+%04X>"):format(code)
end

--- `text` with every invisible or bidirectional control character replaced by its code point as text, "<U+200B>".
--- One for one, so that a difference between two texts stays a difference.
---@param text string
---@return string
function M.show_invisible(text)
  if not text:find "[\226\239]" then return text end
  for _, pattern in ipairs(INVISIBLE) do
    text = text:gsub(pattern, spelled_out)
  end
  return text
end

local function is_continuation(byte) return byte ~= nil and byte >= 0x80 and byte < 0xC0 end

--- The first `max_bytes` bytes of `text`, less a character the cut would split, and how many bytes were left
--- out.
---@param text string
---@param max_bytes integer
---@return string kept
---@return integer dropped
function M.cut(text, max_bytes)
  if #text <= max_bytes then return text, 0 end
  local last = max_bytes
  -- (the byte after the cut continues a character: back to before that character's first byte)
  if is_continuation(text:byte(last + 1)) then
    while last > 0 and is_continuation(text:byte(last)) do
      last = last - 1
    end
    last = math.max(last - 1, 0)
  end
  return text:sub(1, last), #text - last
end

--- `text` as the lines to show it with: cut at newlines (one at its end makes no line), at most `max_bytes` bytes
--- and `max_lines` lines of it, with a last line "... (N more bytes not shown)" when it was cut, and its invisible
--- characters spelled out. Neovim draws other control characters as ^M, ^[ and so on: the bytes reach the buffer,
--- never the terminal.
---@param text string
---@param max_bytes integer
---@param max_lines integer
---@return string[]
function M.lines(text, max_bytes, max_lines)
  local kept, dropped = M.cut(text, max_bytes)
  local lines = vim.split(kept, "\n", { plain = true })
  if dropped == 0 and #lines > 1 and lines[#lines] == "" then lines[#lines] = nil end
  if #lines > max_lines then
    for i = max_lines + 1, #lines do
      -- (each dropped line and the newline before it)
      dropped = dropped + #lines[i] + 1
    end
    lines = vim.list_slice(lines, 1, max_lines)
  end
  for i, line in ipairs(lines) do
    lines[i] = M.show_invisible(line)
  end
  if dropped > 0 then lines[#lines + 1] = ("... (%d more bytes not shown)"):format(dropped) end
  return lines
end

--- `text` without its control characters (C0 but tab and newline, DEL, C1): they say nothing in an article or a
--- name, and Neovim would draw them as ^[ and the like.
---@param text string
---@return string
function M.strip_controls(text) return (text:gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", "")) end

--- The longest address a link may have.
M.URL_MAX_BYTES = 2048

--- Whether `url` is a web address that may be opened or shown as a link's target: http or https, without a
--- space or a control character, of a sane length. The one rule for every link that comes from LeetCode.
---@param url any
---@return boolean
function M.is_web_url(url)
  return type(url) == "string" and #url <= M.URL_MAX_BYTES and url:match "^https?://[^%s%c]+$" ~= nil
end

--- The first line of `text`, of at most `max_bytes` bytes, with its invisible characters spelled out: for a short
--- text shown inside a line of ours.
---@param text string
---@param max_bytes integer
---@return string
function M.one_line(text, max_bytes)
  local line = text:match "^[^\n]*"
  return M.show_invisible((M.cut(line, max_bytes)))
end

return M
