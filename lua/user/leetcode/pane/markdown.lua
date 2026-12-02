-- LeetCode's articles (an editorial, a community solution) made into Markdown fit to show: `render` takes the
-- text LeetCode sent and gives the lines of a buffer that Neovim's Markdown tree-sitter highlights, with what the
-- buffer cannot say in Markdown beside them (the code blocks, the rules). It does what tree-sitter cannot: a body
-- sent as one line of escapes, LeetCode's embedded code blocks and videos, a block of code in several languages
-- shown in one, HTML, entities, images, and simple formulas. The text is untrusted, written by any LeetCode
-- user: no link survives but to http and https, a code block's language is one of languages.lua's or none, and
-- control and invisible characters are removed or spelled out. Nothing is fetched and nothing is run. Pure Lua:
-- it loads in a Neovim without the configuration (tests/leetcode_reader.lua).
local languages = require "user.leetcode.pane.languages"
local queries = require "user.leetcode.queries"
local untrusted = require "user.leetcode.untrusted"

local M = {}

--- How much of an article is shown.
M.MAX_BYTES = 512 * 1024

local SITE = "https://leetcode.com"
-- What stands for a piece set aside while the text around it is rewritten: an inline code span, an embedded code
-- block. The text has no control characters by then, so nothing in it can pass for one.
local SPAN, EMBED = "\1C%d\2", "\1P%s\2"

---@class user.leetcode.pane.Block a code block of the document
---@field first integer its first line of code (from 1); `last` is one less for a block without code
---@field last integer
---@field lang string? LeetCode's slug of its language, when it is a known one
---@field name string the language as shown
---@field others string[] the other languages the block has code in
---@field slugs string[] the slugs of all of its languages that are known
---@field code string

---@class user.leetcode.pane.Document
---@field lines string[]
---@field blocks user.leetcode.pane.Block[]
---@field rules integer[] the lines (from 1) that are a horizontal rule
---@field playground_ids string[] the embedded code blocks to ask LeetCode for, in order, at most queries.PLAYGROUND_MAX
---@field truncated boolean the article was longer than MAX_BYTES

---@class user.leetcode.pane.RenderOptions
---@field lang string? the slug of the language to show a block of several in: the solution's
---@field chosen string? the slug of the language picked in its place
---@field codes table<string, user.leetcode.CodeOfLanguage[]|false>? the embedded code blocks, by id, once LeetCode has sent them
---@field codes_reason string? why there are none (a fixed text)

------------------------------------------------------------------------------------------------- the text

local ESCAPES = { n = "\n", t = "\t", r = "", ['"'] = '"', ["\\"] = "\\" }

-- A body that LeetCode sent as one line, its line ends written as a backslash and an n (older community
-- solutions), with those escapes read. In one pass, so that an escaped backslash before an n stays both.
local function unescaped(text)
  -- (several of them, or an empty line: one alone may be the start of a LaTeX command, "\ne")
  local escaped = select(2, text:gsub("\\n", "")) >= 3 or text:find("\\n\\n", 1, true) ~= nil
  if text:find("\n", 1, true) or not escaped then return text end
  return (text:gsub("\\(.)", function(char) return ESCAPES[char] or ("\\" .. char) end))
end

local function utf8_char(code)
  if code < 0x80 then return string.char(code) end
  if code < 0x800 then return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40) end
  if code < 0x10000 then
    return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
  end
  return string.char(
    0xF0 + math.floor(code / 0x40000),
    0x80 + math.floor(code / 0x1000) % 0x40,
    0x80 + math.floor(code / 0x40) % 0x40,
    0x80 + code % 0x40
  )
end

local NAMED = { nbsp = " ", lt = "<", gt = ">", amp = "&", quot = '"', apos = "'" }

-- `text` with its HTML entities read, each once ("&amp;lt;" is "&lt;"). One that names a control character or
-- no character is dropped.
local function decoded(text)
  return (
    text:gsub("&(#?%w+);", function(name)
      if NAMED[name] then return NAMED[name] end
      local decimal, hex = name:match "^#(%d+)$", name:match "^#[xX](%x+)$"
      local code = decimal and tonumber(decimal) or hex and tonumber(hex, 16)
      if not code then return nil end
      local shown = code == 9
        or code == 10
        or (code >= 32 and code < 127)
        or (code > 159 and code < 0xD800)
        or (code > 0xDFFF and code <= 0x10FFFF)
      return shown and utf8_char(code) or ""
    end)
  )
end

-- A tag's attribute `name`, with its entities read.
local function attribute(tag, name)
  local value = tag:match("%s" .. name .. '%s*=%s*"([^"]*)"') or tag:match("%s" .. name .. "%s*=%s*'([^']*)'")
  return value and decoded(value) or nil
end

-- `url` as a link's destination in Markdown: brackets that would end or wrap it are written as their codes.
local function destination(url)
  return (url:gsub("[()<>]", function(char) return ("%%%02X"):format(char:byte()) end))
end

-- The web address a link's target `target` (as written between the parentheses, a title after it or not) leads
-- to, as a destination: one of LeetCode's own paths made whole, an http or https address as it is; nil for any
-- other (javascript:, file:, data:, a relative path).
local function resolved(target)
  local url = vim.trim(target):match "^<?([^%s>]*)"
  if url:match "^/[^/]" or url == "/" then url = SITE .. url end
  return untrusted.is_web_url(url) and destination(url) or nil
end

-- `text` with its inline code spans set aside into `spans`: what is in them is code, and no rule below is for it.
-- A span ends at the next run of as many backticks, within its paragraph.
local function without_spans(text, spans)
  local out, at = {}, 1
  while true do
    local first, last = text:find("`+", at)
    if not first then break end
    local from, close_first, close_last = last + 1, nil, nil
    while true do
      local next_first, next_last = text:find("`+", from)
      if not next_first then break end
      if next_last - next_first == last - first then
        close_first, close_last = next_first, next_last
        break
      end
      from = next_last + 1
    end
    if close_first and not text:sub(last + 1, close_first - 1):find "\n[ \t]*\n" then
      out[#out + 1] = text:sub(at, first - 1)
      spans[#spans + 1] = text:sub(first, close_last)
      out[#out + 1] = SPAN:format(#spans)
      at = close_last + 1
    else
      out[#out + 1] = text:sub(at, last)
      at = last + 1
    end
  end
  out[#out + 1] = text:sub(at)
  return table.concat(out)
end

------------------------------------------------------------------------------------------------- formulas

-- LaTeX commands that are one character or word.
local COMMANDS = {
  le = "≤",
  leq = "≤",
  ge = "≥",
  geq = "≥",
  ne = "≠",
  neq = "≠",
  approx = "≈",
  equiv = "≡",
  cdot = "·",
  times = "×",
  div = "÷",
  pm = "±",
  log = "log",
  ln = "ln",
  lg = "lg",
  min = "min",
  max = "max",
  gcd = "gcd",
  infty = "∞",
  sum = "Σ",
  prod = "Π",
  lfloor = "⌊",
  rfloor = "⌋",
  lceil = "⌈",
  rceil = "⌉",
  to = "→",
  rightarrow = "→",
  leftarrow = "←",
  Rightarrow = "⇒",
  ["in"] = "∈",
  notin = "∉",
  subseteq = "⊆",
  cup = "∪",
  cap = "∩",
  emptyset = "∅",
  forall = "∀",
  exists = "∃",
  land = "∧",
  lor = "∨",
  neg = "¬",
  oplus = "⊕",
  mid = "|",
  ldots = "…",
  dots = "…",
  cdots = "⋯",
  pi = "π",
  alpha = "α",
  beta = "β",
  delta = "δ",
  Delta = "Δ",
  epsilon = "ε",
  theta = "θ",
  Theta = "Θ",
  lambda = "λ",
  mu = "μ",
  sigma = "σ",
  Omega = "Ω",
  quad = " ",
  qquad = "  ",
  left = "",
  right = "",
  displaystyle = "",
  limits = "",
  bmod = " mod ",
  mod = " mod ",
}
-- Commands that only style their argument.
local WRAPPERS = {
  mathcal = true,
  mathrm = true,
  mathbf = true,
  mathit = true,
  mathbb = true,
  text = true,
  textbf = true,
  textit = true,
  operatorname = true,
  boldsymbol = true,
}
local SPACES = { [","] = " ", [";"] = " ", [":"] = " ", [" "] = " ", ["!"] = "" }
local SUPERSCRIPTS = { "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹" }
local SUBSCRIPTS = { "₀", "₁", "₂", "₃", "₄", "₅", "₆", "₇", "₈", "₉" }

-- The digits of `number` raised or lowered.
local function small(number, glyphs)
  return (number:gsub("%d", function(digit) return glyphs[tonumber(digit) + 1] end))
end

-- What stands between a group's braces, in parentheses when it is more than one word.
local function grouped(group)
  local inner = vim.trim(group:sub(2, -2))
  return inner:match "^[%w.]+$" and inner or ("(" .. inner .. ")")
end

-- The longest formula that is made plain text.
local FORMULA_MAX_BYTES = 400

-- The formula `tex` as plain text ("O(n²)" for "O(n^2)"), or nil when it is long or uses a command that is not
-- known here: it is then shown as it was written.
local function plain_formula(tex)
  if #tex > FORMULA_MAX_BYTES then return nil end
  local text, before = tex, nil
  repeat
    before = text
    text = text:gsub(
      "\\d?frac%s*(%b{})%s*(%b{})",
      function(over, under) return grouped(over) .. "/" .. grouped(under) end
    )
  until text == before
  text = text:gsub("\\sqrt%s*(%b{})", function(group) return "√" .. grouped(group) end)
  repeat
    before = text
    text = text:gsub("\\(%a+)%s*(%b{})", function(name, group)
      if WRAPPERS[name] then return group:sub(2, -2) end
    end)
  until text == before
  text = text:gsub("\\([,;:! ])", SPACES):gsub("\\([%%{}_#&$])", "%1")
  text = text:gsub("\\(%a+)", function(name) return COMMANDS[name] end)
  if text:find("\\", 1, true) then return nil end
  text = text:gsub("%^(%b{})", function(group)
    local inner = group:sub(2, -2)
    return inner:match "^%d+$" and small(inner, SUPERSCRIPTS) or ("^" .. grouped(group))
  end)
  text = text:gsub("%^(%d+)", function(number) return small(number, SUPERSCRIPTS) end)
  text = text:gsub("_(%b{})", function(group)
    local inner = group:sub(2, -2)
    return inner:match "^%d+$" and small(inner, SUBSCRIPTS) or ("_" .. grouped(group))
  end)
  text = text:gsub("_(%d+)", function(number) return small(number, SUBSCRIPTS) end)
  return vim.trim((text:gsub("[{}]", ""):gsub("%s+", " ")))
end

---------------------------------------------------------------------------------------------------- prose

local function image(alt, url)
  alt = vim.trim((alt:gsub("[%[%]\n]", " ")))
  if alt == "" then alt = "picture" end
  if untrusted.is_web_url(url) and vim.startswith(url, "https://") then
    return ("[Image: %s](%s)"):format(alt, destination(url))
  end
  return ("Image: %s (on the website)"):format(alt)
end

-- HTML that stands for Markdown, by tag; `true` for a tag that is dropped, its text kept.
local TAGS = {
  br = "\n",
  hr = "\n\n---\n\n",
  b = "**",
  strong = "**",
  i = "*",
  em = "*",
  code = "`",
  pre = "\n```\n",
  p = "\n\n",
  div = "\n",
  li = { "\n- ", "" },
  sup = { "^", "" },
  sub = { "_", "" },
  details = "\n",
  h1 = { "\n\n# ", "\n\n" },
  h2 = { "\n\n## ", "\n\n" },
  h3 = { "\n\n### ", "\n\n" },
  h4 = { "\n\n#### ", "\n\n" },
  h5 = { "\n\n##### ", "\n\n" },
  h6 = { "\n\n###### ", "\n\n" },
}
for _, name in ipairs {
  "span",
  "center",
  "font",
  "u",
  "s",
  "strike",
  "small",
  "big",
  "mark",
  "ul",
  "ol",
  "blockquote",
  "section",
  "article",
  "figure",
  "figcaption",
  "table",
  "thead",
  "tbody",
  "tr",
  "td",
  "th",
  "video",
  "source",
  "lcvideo",
} do
  TAGS[name] = ""
end

-- The rules below read a text that anyone may have written to be slow to read. Each goes through the text
-- once: none looks from every start to the text's end for an end that is not there.

-- `text` with each piece between `open` and the next `close` given to `replace`, and replaced by what it
-- returns (kept when that is nil). Stops at the first `open` without a `close`.
local function without_delimited(text, open, close, replace)
  local out, at = {}, 1
  while true do
    local first = text:find(open, at, true)
    local last = first and text:find(close, first + #open, true)
    if not last then break end
    local after = last + #close
    out[#out + 1] = text:sub(at, first - 1)
    out[#out + 1] = replace(text:sub(first + #open, last - 1)) or text:sub(first, after - 1)
    at = after
  end
  out[#out + 1] = text:sub(at)
  return table.concat(out)
end

-- The longest tag or link in angle brackets that is read as one.
local ANGLE_MAX_BYTES = 600

-- `text` with each "<" given to `replace`, with the text from it on (at most ANGLE_MAX_BYTES): what it returns
-- takes the place of as many bytes as it says; nil leaves the "<" as text.
local function at_angles(text, replace)
  local out, at = {}, 1
  while true do
    local open = text:find("<", at, true)
    if not open then break end
    local replacement, length = replace(text:sub(open, open + ANGLE_MAX_BYTES))
    out[#out + 1] = text:sub(at, open - 1)
    out[#out + 1] = replacement or "<"
    at = open + (replacement and length or 1)
  end
  out[#out + 1] = text:sub(at)
  return table.concat(out)
end

-- What an HTML tag at the start of `window` becomes, and the tag's length; nothing for what is no tag known
-- here, which stays text. `links` holds the targets of the links that are open.
local function html(window, links)
  local slash, name, rest = window:match "^<(/?)(%a%w*)([^>]*)>"
  if not name then return nil end
  local length = #slash + #name + #rest + 2
  local closes = slash == "/"
  name = name:lower()
  if name == "iframe" then
    if closes then return "", length end
    local src = attribute(rest, "src") or ""
    local id = src:match "^https://leetcode%.com/playground/([^/]+)/shared$"
    if id and queries.playground.is_id(id) then return "\n" .. EMBED:format(id) .. "\n", length end
    if untrusted.is_web_url(src) and vim.startswith(src, "https://") then
      return ("\n▶ [Video](%s)\n"):format(destination(src)), length
    end
    return "\n▶ A video is on the website (o)\n", length
  end
  if name == "img" then return image(attribute(rest, "alt") or "", attribute(rest, "src") or ""), length end
  if name == "a" then
    if closes then
      local url = table.remove(links)
      return url and ("](%s)"):format(url) or "", length
    end
    local url = resolved(attribute(rest, "href") or "")
    links[#links + 1] = url or false
    return url and "[" or "", length
  end
  if name == "summary" then return closes and "**\n" or "\n**▸ ", length end
  local markdown = TAGS[name]
  if type(markdown) == "table" then markdown = markdown[closes and 2 or 1] end
  if markdown then return markdown, length end
end

-- A link in angle brackets at the start of `window` that leads nowhere allowed: its target as text.
local function unsafe_autolink(window)
  local target = window:match "^<(%a[%w+.%-]*:[^>%s]*)>"
  if target and not untrusted.is_web_url(target) then return target, #target + 2 end
end

-- How far back from a link's "](" its text is looked for, to tell an image from a link.
local LABEL_MAX_BYTES = 300

-- Where the target that starts at `from` ends: at its closing parenthesis, with pairs of parentheses inside it
-- as Markdown allows them; nil for one that does not end on its line or is longer than an address may be.
local function target_end(text, from)
  local depth = 0
  for at = from, math.min(#text, from + untrusted.URL_MAX_BYTES + 200) do
    local byte = text:byte(at)
    if byte == 10 then return nil end
    if byte == 40 then depth = depth + 1 end
    if byte == 41 then
      if depth == 0 then return at end
      depth = depth - 1
    end
  end
end

-- `text` with the target of every link and image checked: a link keeps a target that leads to http or https
-- (one of LeetCode's own paths made whole) and loses any other, its text staying; an image becomes a link to
-- it, or a line that says where it is.
local function with_safe_links(text)
  local out, at = {}, 1
  while true do
    local mid = text:find("](", at, true)
    if not mid then break end
    local close = target_end(text, mid + 2)
    if not close then
      out[#out + 1] = text:sub(at, mid + 1)
      at = mid + 2
    else
      local target = text:sub(mid + 2, close - 1)
      local label = text:sub(math.max(at, mid - LABEL_MAX_BYTES), mid - 1):match "^.*!%[([^%[%]\n]*)$"
      if label then
        out[#out + 1] = text:sub(at, mid - #label - 3)
        out[#out + 1] = image(label, vim.trim(target):match "^<?([^%s>]*)")
      else
        local url = resolved(target)
        out[#out + 1] = text:sub(at, mid)
        if url then out[#out + 1] = ("(%s)"):format(url) end
      end
      at = close + 1
    end
  end
  out[#out + 1] = text:sub(at)
  return table.concat(out)
end

-- The prose `text` (what is outside the fenced code) as Markdown fit to show; the ids of its embedded code
-- blocks stay in it as EMBED lines.
local function prose(text)
  local spans, links = {}, {}
  text = without_spans(text, spans)
  text = without_delimited(text, "<!--", "-->", function() return "" end)
  text = ("\n" .. text):gsub("\n[ \t]*%[TOC%][ \t]*", "\n"):sub(2)
  text = without_delimited(text, "!?!", "!?!", function() return "\nA slideshow is on the website (o)\n" end)
  text = at_angles(text, function(window) return html(window, links) end)
  -- (after the tags: "&lt;b&gt;" is the text "<b>", no tag)
  text = decoded(text)
  -- Formulas ($$...$$, and $...$ without a space inside its dollars, which a price has), where they are simple.
  text = without_delimited(text, "$$", "$$", function(tex)
    if tex ~= "" and not tex:find "\n[ \t]*\n" then return plain_formula(tex) end
  end)
  text = text:gsub("%$([^$\n]+)%$", function(tex)
    if not (tex:match "^%s" or tex:match "%s$") then return plain_formula(tex) end
  end)
  text = at_angles(with_safe_links(text), unsafe_autolink)
  return (text:gsub("\1C(%d+)\2", function(index) return spans[tonumber(index)] end))
end

-- The line `line` of prose when it opens or closes a fence that the split below did not see (in a list or a
-- quote), without a language that is none of languages.lua's; any other line as it is.
local function with_known_fence(line)
  local before, fence, info = line:match "^([%s>%-*+%d.)]*)(```+)(.*)$"
  if not fence then
    before, fence, info = line:match "^([%s>%-*+%d.)]*)(~~~+)(.*)$"
  end
  if not fence then return line end
  local name = info:match "^%s*([^%s`]+)" or ""
  return before .. fence .. (languages.is_parser(name) and name or "")
end

-- (not gsub("%s+$", ""), which looks from every space of a long run to the line's end)
local function without_trailing_space(line)
  local last = #line
  while last > 0 and line:find("^%s", last) do
    last = last - 1
  end
  return line:sub(1, last)
end

local function is_rule(line)
  local marks = line:gsub("%s", "")
  return line:match "^ ? ? ?[%-*_]" ~= nil
    and (marks:match "^%-%-%-+$" or marks:match "^%*%*%*+$" or marks:match "^___+$") ~= nil
end

-- Whether `line` is the definition of a link by reference that leads nowhere allowed.
local function is_unsafe_reference(line)
  local target = line:match "^ ? ? ?%[[^%]]*%]:%s*(.*)$"
  return target ~= nil and resolved(target) == nil
end

------------------------------------------------------------------------------------------------- the code

-- `text` cut into its fenced code blocks ({ code = lines, info = <what follows the opening fence> }) and the
-- prose between them ({ prose = text }), by CommonMark's fences: up to three spaces, three or more backticks or
-- tildes, closed by as many or more; one that is not closed runs to the end.
local function segments_of(text)
  local segments, pending, fence = {}, {}, nil
  local function end_prose()
    if #pending > 0 then segments[#segments + 1] = { prose = table.concat(pending, "\n") } end
    pending = {}
  end
  for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
    if fence then
      local closing = line:match("^ ? ? ?(" .. fence.char .. "+)%s*$")
      if closing and #closing >= fence.length then
        segments[#segments + 1] = { code = fence.lines, info = fence.info }
        fence = nil
      else
        fence.lines[#fence.lines + 1] = line
      end
    else
      local run, info = line:match "^ ? ? ?(```+)([^`]*)$"
      if not run then
        run, info = line:match "^ ? ? ?(~~~+)(.*)$"
      end
      if not run then
        -- (a fence on the line of a list's marker: the marker stays a line of prose)
        local marker
        marker, run, info = line:match "^(%s*[-*+])%s+(```+)([^`]*)$"
        if not run then
          marker, run, info = line:match "^(%s*%d+[.)])%s+(```+)([^`]*)$"
        end
        if run then pending[#pending + 1] = marker end
      end
      if run then
        end_prose()
        fence = { char = run:sub(1, 1), length = #run, info = vim.trim(info), lines = {} }
      else
        pending[#pending + 1] = line
      end
    end
  end
  if fence then segments[#segments + 1] = { code = fence.lines, info = fence.info } end
  end_prose()
  return segments
end

---@class user.leetcode.pane.Code one language's code of a block
---@field label string the language as the article names it
---@field code string[]

-- The document under construction.
local function builder(opts)
  ---@type user.leetcode.pane.Document
  local doc = { lines = {}, blocks = {}, rules = {}, playground_ids = {}, truncated = false }
  local lines = doc.lines
  local build = { doc = doc }

  local function blank()
    if #lines > 0 and lines[#lines] ~= "" then lines[#lines + 1] = "" end
  end

  function build.text(line)
    if line == "" then return blank() end
    lines[#lines + 1] = untrusted.show_invisible(line)
  end

  function build.rule()
    -- (after an empty line: under a line of text, "---" would make that line a heading)
    blank()
    lines[#lines + 1] = "---"
    doc.rules[#doc.rules + 1] = #lines
    lines[#lines + 1] = ""
  end

  --- A block of code in one or more languages, of which one is shown: the one picked, else the solution's, else
  --- the first.
  ---@param codes user.leetcode.pane.Code[]
  function build.block(codes)
    local known = vim.tbl_map(function(code) return languages.find(code.label) or false end, codes)
    local function index_of(slug)
      for i, language in ipairs(known) do
        if slug and language and language.slug == slug then return i end
      end
    end
    local function name_of(i)
      if known[i] then return known[i].name end
      local label = untrusted.one_line(untrusted.strip_controls(codes[i].label), 24)
      return label ~= "" and label or "Code"
    end
    local shown = index_of(opts.chosen) or index_of(opts.lang) or 1
    local code = vim.tbl_map(untrusted.show_invisible, codes[shown].code)
    local longest = 0
    for _, line in ipairs(code) do
      for run in line:gmatch "`+" do
        longest = math.max(longest, #run)
      end
    end
    -- (longer than any run of backticks in the code, which so cannot close it)
    local fence = ("`"):rep(math.max(3, longest + 1))
    local others, slugs = {}, {}
    for i in ipairs(codes) do
      if i ~= shown then others[#others + 1] = name_of(i) end
      if known[i] then slugs[#slugs + 1] = known[i].slug end
    end
    blank()
    lines[#lines + 1] = fence .. (known[shown] and known[shown].parser or "")
    doc.blocks[#doc.blocks + 1] = {
      first = #lines + 1,
      last = #lines + #code,
      lang = known[shown] and known[shown].slug or nil,
      name = name_of(shown),
      others = others,
      slugs = slugs,
      code = table.concat(code, "\n"),
    }
    vim.list_extend(lines, code)
    lines[#lines + 1] = fence
    lines[#lines + 1] = ""
  end

  --- LeetCode's embedded code block `id`: its code when it was loaded, else a line that says why not.
  function build.embedded(id)
    local ids = doc.playground_ids
    if not vim.tbl_contains(ids, id) then
      if #ids >= queries.PLAYGROUND_MAX then
        blank()
        lines[#lines + 1] = "*Code block not loaded: the article has too many. o opens it on the website.*"
        return blank()
      end
      ids[#ids + 1] = id
    end
    local codes = opts.codes and opts.codes[id]
    if codes then
      return build.block(
        vim.tbl_map(
          function(code) return { label = code.lang, code = vim.split(code.code, "\n", { plain = true }) } end,
          codes
        )
      )
    end
    blank()
    if opts.codes then
      lines[#lines + 1] = "*Code block not available.*"
    else
      lines[#lines + 1] = ("*Code block not loaded: %s R tries again.*"):format(
        opts.codes_reason or "not asked for yet."
      )
    end
    blank()
  end

  return build
end

--- The document of the article `text`, as LeetCode sent it.
---@param text string
---@param opts user.leetcode.pane.RenderOptions?
---@return user.leetcode.pane.Document
function M.render(text, opts)
  local build = builder(opts or {})
  local kept, dropped = untrusted.cut(text, M.MAX_BYTES)
  text = untrusted.strip_controls(unescaped(kept):gsub("\r\n?", "\n"))

  -- Consecutive fences that each name a tab ("```python3 []"), with only empty lines between, are one block in
  -- several languages, as the website shows them.
  local group = nil
  local function end_group()
    if group then build.block(group) end
    group = nil
  end
  for _, segment in ipairs(segments_of(text)) do
    if segment.code then
      local code = { label = segment.info:match "^([^%s%[]+)" or "", code = segment.code }
      if segment.info:find "%[.-%]" then
        group = group or {}
        group[#group + 1] = code
      else
        end_group()
        build.block { code }
      end
    elseif not (group and segment.prose:match "^%s*$") then
      end_group()
      for _, line in ipairs(vim.split(prose(segment.prose), "\n", { plain = true })) do
        line = without_trailing_space(line)
        local embedded = line:match "^%s*\1P(.-)\2$"
        if embedded then
          build.embedded(embedded)
        elseif is_rule(line) then
          build.rule()
        elseif not is_unsafe_reference(line) then
          -- (an EMBED that is not a line of its own is no code block: nothing of it is shown)
          build.text(with_known_fence((line:gsub("\1P.-\2", ""))))
        end
      end
    end
  end
  end_group()

  local doc = build.doc
  if dropped > 0 then
    doc.truncated = true
    build.text ""
    build.text "*(The rest is too long for this view: o opens it on the website.)*"
  end
  while doc.lines[#doc.lines] == "" do
    doc.lines[#doc.lines] = nil
  end
  return doc
end

return M
