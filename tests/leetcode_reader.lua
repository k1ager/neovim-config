-- The parts of the LeetCode views (submissions, editorial, community solutions) that need neither leetcode.nvim nor
-- the configuration: the queries and the readers of their answers (lua/user/leetcode/queries.lua), LeetCode's
-- articles made into Markdown (pane/markdown.lua, pane/languages.lua), and the rows of the lists and a
-- submission's page (pane/layout.lua).
--   tests/run.sh leetcode_reader
-- prints "ok: N checks", or what failed and exits with 1. Run it after changing those files. The answers here are
-- built from what LeetCode's schema says of them, not recorded from LeetCode with a session.
local harness = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/harness.lua")
local ok = harness.ok

local repo = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(debug.getinfo(1, "S").source:sub(2)))))
vim.opt.rtp:prepend(repo)

local queries = require "user.leetcode.queries"
local markdown = require "user.leetcode.pane.markdown"
local languages = require "user.leetcode.pane.languages"
local layout = require "user.leetcode.pane.layout"
local untrusted = require "user.leetcode.untrusted"

local function same(a, b) return vim.deep_equal(a, b) end
local function show(value) return vim.inspect(value) end
local function has(text, piece) return text:find(piece, 1, true) ~= nil end

---------------------------------------------------------------------------------------------------- queries
local MARK = "slug-with-a-mark"
for name, built in pairs {
  submission_list = { queries.submission_list.request(MARK, 20, "key") },
  submission = { queries.submission.request "1234" },
  editorial = { queries.editorial.request(MARK) },
  playground = { queries.playground.request { "abc_1", "Def-2" } },
  solution_list = { queries.solution_list.request(MARK, 15, "recent", "python3") },
  solution = { queries.solution.request "42" },
} do
  local query, variables = built[1], built[2]
  local operation = query:match "^%s*query (%a+)%("
  ok(name .. ": a named operation of OPERATIONS", vim.tbl_contains(queries.OPERATIONS, operation), query)
  ok(
    name .. ": no value is in the query's text",
    not has(query, MARK) and not has(query, "1234") and not has(query, "abc_1") and not has(query, '"'),
    query
  )
  ok(name .. ": the values are in the variables", next(variables) ~= nil, show(variables))
end
local _, list_variables = queries.submission_list.request("two-sum", 20, "key")
ok(
  "a page of submissions: the slug, how many are loaded, the page's size and the last answer's key",
  same(list_variables, { questionSlug = "two-sum", offset = 20, limit = 20, lastKey = "key" }),
  show(list_variables)
)
local _, detail_variables = queries.submission.request "1234567890"
ok("a submission is asked for by its id as a number", same(detail_variables, { submissionId = 1234567890 }))
ok("an id that is no digits is a programming error", not pcall(queries.submission.request, "12a"))
local solutions_query, solutions_variables = queries.solution_list.request("two-sum", 0, "votes", nil)
ok(
  "solutions in any language: an empty list of tags, the order one of two fixed words",
  same(solutions_variables, { questionSlug = "two-sum", skip = 0, first = 15, tagSlugs = {} })
    and has(solutions_query, "orderBy: MOST_VOTES")
    and vim.json.encode(solutions_variables):find('"tagSlugs":[]', 1, true) ~= nil,
  show(solutions_variables)
)
ok("an order that is none is a programming error", not pcall(queries.solution_list.request, "two-sum", 0, "x"))
local playground_query, playground_variables = queries.playground.request { "abc", "def" }
ok(
  "the code of several blocks is one request, each under a name of its own",
  has(playground_query, "p1: allPlaygroundCodes(uuid: $u1)")
    and has(playground_query, "p2: allPlaygroundCodes(uuid: $u2)")
    and same(playground_variables, { u1 = "abc", u2 = "def" }),
  playground_query
)
ok(
  "an id of another form, or more than 12 blocks, is a programming error",
  not pcall(queries.playground.request, { "a/b" })
    and not pcall(queries.playground.request, vim.split(("x "):rep(13), " ", { trimempty = true }))
)

local ROW = {
  id = "1234",
  status = 10,
  statusDisplay = "Accepted",
  lang = "python3",
  langName = "Python3",
  runtime = "52 ms",
  memory = "17.9 MB",
  timestamp = "1764600000",
  isPending = "Not Pending",
}
local LIST = { questionSubmissionList = { lastKey = "next", hasNext = true, submissions = { ROW } } }
local list = queries.submission_list.read(LIST)
ok(
  "a page of submissions is read",
  same(list, {
    rows = {
      {
        id = "1234",
        status = 10,
        status_text = "Accepted",
        lang = "python3",
        lang_name = "Python3",
        runtime = "52 ms",
        memory = "17.9 MB",
        timestamp = 1764600000,
        pending = false,
      },
    },
    last_key = "next",
    has_next = true,
  }),
  show(list)
)
ok(
  "no list (signed out, or an expired session) is told apart from an empty one",
  queries.submission_list.read({ questionSubmissionList = vim.NIL }).absent
    and queries.submission_list.read({ questionSubmissionList = { submissions = vim.NIL } }).absent
    and not queries.submission_list.read({ questionSubmissionList = { submissions = {} } }).absent
)
local function with(base, path, value)
  local copy = vim.deepcopy(base)
  local at = copy
  for i = 1, #path - 1 do
    at = at[path[i]]
  end
  at[path[#path]] = value
  return copy
end
for field, path in pairs {
  id = "questionSubmissionList.submissions[1].id",
  statusDisplay = "questionSubmissionList.submissions[1].statusDisplay",
  timestamp = "questionSubmissionList.submissions[1].timestamp",
} do
  for _, bad in ipairs { vim.NIL, {}, true, "x y" } do
    if not (field == "statusDisplay" and bad == "x y") then
      local model, where =
        queries.submission_list.read(with(LIST, { "questionSubmissionList", "submissions", 1, field }, bad))
      ok(
        ("a row whose %s is %s: no model, and the field's path"):format(field, show(bad)),
        model == nil and where == path,
        show { model, where }
      )
    end
  end
end
ok(
  "a row's other fields may be missing, and a pending one is known by either form",
  queries.submission_list.read({
    questionSubmissionList = {
      submissions = { { id = 7, statusDisplay = "Pending", timestamp = 5, isPending = true } },
    },
  }).rows[1].pending
    and queries.submission_list.read(with(LIST, { "questionSubmissionList", "submissions", 1, "isPending" }, "Pending")).rows[1].pending
)

local DETAIL = {
  submissionDetails = {
    runtimeDisplay = "52 ms",
    runtimePercentile = 87.3,
    memoryDisplay = "17.9 MB",
    memoryPercentile = 45.12,
    code = "class Solution:\n    pass",
    timestamp = 1764600000,
    statusCode = 11,
    lang = { name = "python3", verboseName = "Python3" },
    question = { titleSlug = "two-sum" },
    runtimeError = vim.NIL,
    compileError = "",
    lastTestcase = "[3,3]\n6",
    codeOutput = "[0,0]",
    expectedOutput = "[0,1]",
    stdOutput = "",
    totalCorrect = 38,
    totalTestcases = 57,
  },
}
local detail = queries.submission.read(DETAIL)
ok(
  "a submission is read; what LeetCode sends empty counts as not there",
  detail.code == "class Solution:\n    pass"
    and detail.slug == "two-sum"
    and detail.status == 11
    and detail.last_input == "[3,3]\n6"
    and detail.stdout == nil
    and detail.compile_error == nil
    and detail.runtime_error == nil
    and detail.passed == 38,
  show(detail)
)
ok("no details: told apart", queries.submission.read({ submissionDetails = vim.NIL }).absent)
ok(
  "a submission without its code or its problem: no model, and the field's path",
  select(2, queries.submission.read(with(DETAIL, { "submissionDetails", "code" }, vim.NIL))) == "submissionDetails.code"
    and select(2, queries.submission.read(with(DETAIL, { "submissionDetails", "question" }, vim.NIL)))
      == "submissionDetails.question.titleSlug"
)
ok(
  "a submission LeetCode still judges has no status",
  queries.submission.read(with(DETAIL, { "submissionDetails", "statusCode" }, vim.NIL)).status == nil
)

ok("no editorial", queries.editorial.read({ ugcArticleOfficialSolutionArticle = vim.NIL }).absent)
local locked = queries.editorial.read { ugcArticleOfficialSolutionArticle = { canSee = false, content = "a teaser" } }
ok("a locked editorial: nothing of its content", locked.locked and locked.content == nil, show(locked))
ok(
  "an editorial",
  same(
    queries.editorial.read { ugcArticleOfficialSolutionArticle = { canSee = true, title = "Two Sum", content = "# x" } },
    { title = "Two Sum", content = "# x" }
  )
)
local codes = queries.playground.read(
  { p1 = { { langSlug = "python3", code = "a" }, { langSlug = 5, code = "b" } }, p2 = vim.NIL },
  { "abc", "def" }
)
ok(
  "the blocks' code by id; a block LeetCode sent nothing for is marked",
  same(codes, { abc = { { lang = "python3", code = "a" } }, def = false }),
  show(codes)
)
local NODE = {
  topicId = 42,
  title = "Hash map",
  slug = "hash-map",
  hitCount = 2400000,
  createdAt = "2023-08-01T10:00:00+00:00",
  reactions = { { count = 3, reactionType = "DOWNVOTE" }, { count = 1234, reactionType = "UPVOTE" } },
  tags = { { slug = "python3" }, { slug = "array" }, { name = "no slug" } },
  author = { userName = "someone" },
}
local SOLUTIONS = { ugcArticleSolutionArticles = { totalNum = 3000, edges = { { node = NODE } } } }
local solutions = queries.solution_list.read(SOLUTIONS)
ok(
  "a page of community solutions is read",
  same(solutions, {
    rows = {
      {
        id = "42",
        title = "Hash map",
        slug = "hash-map",
        votes = 1234,
        views = 2400000,
        date = "2023-08-01",
        author = "someone",
        tags = { "python3", "array" },
      },
    },
    total = 3000,
  }),
  show(solutions)
)
ok(
  "a solution's slug of another form gives no page on the website",
  queries.solution_list.read(with(SOLUTIONS, { "ugcArticleSolutionArticles", "edges", 1, "node", "slug" }, "a/../b")).rows[1].slug
    == nil
)
ok("no solution (deleted)", queries.solution.read({ ugcArticleSolutionArticle = vim.NIL }).absent)
ok(
  "a solution without content: no model, and the field's path",
  select(2, queries.solution.read { ugcArticleSolutionArticle = { title = "x" } })
    == "ugcArticleSolutionArticle.content"
)
local long =
  queries.solution.read { ugcArticleSolutionArticle = { title = ("t"):rep(1000), content = ("c"):rep(600 * 1024) } }
ok("texts are cut to a size", #long.title == 300 and #long.content == 512 * 1024, show { #long.title, #long.content })

-- Any shape of answer: a reader gives a model or a path, and never raises.
local READERS = {
  { queries.submission_list.read, LIST },
  { queries.submission.read, DETAIL },
  { queries.editorial.read, { ugcArticleOfficialSolutionArticle = { canSee = true, title = "t", content = "c" } } },
  { queries.solution_list.read, SOLUTIONS },
  {
    queries.solution.read,
    { ugcArticleSolutionArticle = { title = "t", content = "c", author = { userName = "a" } } },
  },
  { function(data) return queries.playground.read(data, { "abc" }) end, { p1 = { { langSlug = "c", code = "x" } } } },
}
local WRONG = { vim.NIL, true, 0, -1, 1.5, "", "text", {}, { 1 }, { a = 1 } }
local function every_path(value, path, found)
  if type(value) ~= "table" then return found end
  for key, child in pairs(value) do
    local here = vim.list_extend(vim.list_slice(path), { key })
    found[#found + 1] = here
    every_path(child, here, found)
  end
  return found
end
local raised, tried = {}, 0
for index, case in ipairs(READERS) do
  local read, answer = case[1], case[2]
  for _, path in ipairs(every_path(answer, {}, {})) do
    for _, wrong in ipairs(WRONG) do
      tried = tried + 1
      local ran, model, where = pcall(read, with(answer, path, wrong))
      if not ran or (model == nil and type(where) ~= "string") then
        raised[#raised + 1] = ("reader %d at %s = %s: %s"):format(
          index,
          table.concat(vim.tbl_map(tostring, path), "."),
          show(wrong),
          tostring(model)
        )
      end
    end
  end
  for _, wrong in ipairs(WRONG) do
    local ran, model, where = pcall(read, wrong)
    if not ran or (model == nil and type(where) ~= "string") then
      raised[#raised + 1] = ("reader %d of %s"):format(index, show(wrong))
    end
  end
end
ok(
  ("no reader raises on a wrong type at any field (%d answers tried)"):format(tried),
  #raised == 0 and tried > 500,
  table.concat(raised, "\n")
)

-------------------------------------------------------------------------------------------------- languages
ok(
  "a language is found by its slug, its shown name or another name, in any case",
  languages.find("python3").parser == "python"
    and languages.find("C++").slug == "cpp"
    and languages.find(" Golang ").name == "Go"
    and languages.find("CSharp").parser == "c_sharp"
    and languages.find "../../x" == nil
    and languages.find(5) == nil
)

--------------------------------------------------------------------------------------------------- articles
local function render(text, opts) return markdown.render(text, opts) end
local function text_of(doc) return table.concat(doc.lines, "\n") end

local plain = render "# Title\n\nSome **bold** text.\n\n```python\nprint(1)\n```\nAfter."
ok(
  "Markdown stays Markdown, and a code block is noted with its language",
  same(plain.lines, { "# Title", "", "Some **bold** text.", "", "```python", "print(1)", "```", "", "After." })
    and same(plain.blocks, {
      { first = 6, last = 6, lang = "python", name = "Python", others = {}, slugs = { "python" }, code = "print(1)" },
    }),
  show(plain)
)
local escaped =
  render [[# Intuition\nUse a map.\n\n```C++ []\nint a = 1; // \\n stays\n```\n```Python3 []\na = "x"\n```\nDone.]]
ok(
  "a body sent as one line of escapes is read, an escaped backslash kept",
  escaped.lines[1] == "# Intuition" and escaped.lines[2] == "Use a map." and has(text_of(escaped), "// \\n stays"),
  show(escaped.lines)
)
ok(
  "consecutive fences that name a tab are one block, shown in the first language without another choice",
  #escaped.blocks == 1 and escaped.blocks[1].name == "C++" and same(escaped.blocks[1].others, { "Python3" }),
  show(escaped.blocks)
)
local in_python = render("```C++ []\nint a;\n```\n\n```Python3 []\na = 1\n```", { lang = "python3" })
ok(
  "in the solution's language when the block has it",
  in_python.blocks[1].lang == "python3" and in_python.blocks[1].code == "a = 1" and in_python.lines[1] == "```python",
  show(in_python)
)
local picked = render("```C++ []\nint a;\n```\n```Python3 []\na = 1\n```", { lang = "python3", chosen = "cpp" })
ok("or in the language picked", picked.blocks[1].lang == "cpp" and same(picked.blocks[1].slugs, { "cpp", "python3" }))
local unknown = render "```../../evil\nx\n```\n\n~~~\ny\n~~~"
ok(
  "a language that is none of ours names no parser: the fence has no info",
  unknown.lines[1] == "```"
    and unknown.blocks[1].lang == nil
    and unknown.blocks[1].name == "../../evil"
    and #unknown.blocks == 2,
  show(unknown)
)
local ticks = render "````\na ``` b\n`````` c\n````"
ok(
  "a fence is longer than any run of backticks in its code",
  ticks.lines[1] == "```````" and ticks.lines[2] == "a ``` b" and ticks.lines[4] == "```````",
  show(ticks.lines)
)
ok("a fence that is not closed runs to the end", render("```py\na\nb").blocks[1].code == "a\nb")

local EDITORIAL = table.concat({
  "[TOC]",
  "## Solution",
  "---",
  '<div class="video-container"><lcvideo><iframe src="https://player.vimeo.com/video/1" width="640"></iframe></lcvideo></div>',
  "<div>&nbsp;</div>",
  "### Approach 1",
  "Time: $$O(n^2)$$ and $O(\\log n)$, not $\\weird{x}$.",
  '<iframe src="https://leetcode.com/playground/abc123/shared" frameBorder="0" width="100%" height="500" name="abc123"></iframe>',
  "<!-- a comment -->",
  '<iframe src="https://leetcode.com/playground/def456/shared"></iframe>',
  '<iframe src="https://leetcode.com/playground/abc123/shared"></iframe>',
}, "\n")
local first = render(EDITORIAL)
ok(
  "an editorial: the contents line and comments go, a video is a link, a rule is noted",
  not has(text_of(first), "[TOC]")
    and not has(text_of(first), "comment")
    and has(text_of(first), "▶ [Video](https://player.vimeo.com/video/1)")
    and #first.rules == 1
    and first.lines[first.rules[1]] == "---"
    and first.lines[first.rules[1] - 1] == "",
  show(first.lines)
)
ok(
  "its embedded code blocks are named once each, in order",
  same(first.playground_ids, { "abc123", "def456" }),
  show(first.playground_ids)
)
ok(
  "simple formulas are plain text; one with an unknown command stays as written",
  has(text_of(first), "Time: O(n²) and O(log n), not $\\weird{x}$."),
  text_of(first)
)
ok(
  "before its code is there a block says so",
  has(
    text_of(render(EDITORIAL, { codes_reason = "Could not reach LeetCode." })),
    "*Code block not loaded: Could not reach LeetCode. R tries again.*"
  )
)
local loaded = render(EDITORIAL, {
  lang = "python3",
  codes = {
    abc123 = { { lang = "cpp", code = "int a;" }, { lang = "python3", code = "a = 1\nb = 2" } },
    def456 = false,
  },
})
ok(
  "with its code: each block in the solution's language, a block LeetCode has no code for says so",
  #loaded.blocks == 2
    and loaded.blocks[1].code == "a = 1\nb = 2"
    and same(loaded.blocks[1].others, { "C++" })
    and has(text_of(loaded), "*Code block not available.*"),
  show(loaded)
)
local many = {}
for i = 1, 20 do
  many[i] = ('<iframe src="https://leetcode.com/playground/id%d/shared"></iframe>'):format(i)
end
local capped = render(table.concat(many, "\n"))
ok(
  "at most 12 embedded blocks are asked for; the others say where they are",
  #capped.playground_ids == 12 and select(2, text_of(capped):gsub("too many", "")) == 8,
  show(capped.playground_ids)
)
ok(
  "an embedded block of another form is no block",
  #render(
      '<iframe src="https://leetcode.com/playground/a b/shared"></iframe><iframe src="javascript:alert(1)"></iframe>'
    ).playground_ids == 0
)

local HTML = "<p>One<br>two <b>bold</b> <i>it</i> <code>x&lt;y</code> 2<sup>10</sup> a<sub>i</sub></p>"
  .. '<a href="/problems/two-sum/">Two Sum</a> <a href="javascript:alert(1)">bad</a> vector<int> v; a &lt; b &amp;&amp; c &amp;lt;'
local html = text_of(render(HTML))
ok(
  "HTML that stands for Markdown is made Markdown; other tags stay as text",
  has(html, "One\ntwo **bold** *it* `x<y` 2^10 a_i")
    and has(html, "[Two Sum](https://leetcode.com/problems/two-sum/)")
    and has(html, " bad ")
    and not has(html, "javascript")
    and has(html, "vector<int> v; a < b && c &lt;"),
  html
)
local IMAGES =
  '![a [pic]](https://assets.leetcode.com/x.png "title") ![rel](../img/x.png) <img src="http://x/y.png" alt="plain">'
local images = text_of(render(IMAGES))
ok(
  "an image is a link to it, when it is an https address; nothing is fetched",
  has(images, "[rel]") == false
    and has(images, "Image: rel (on the website)")
    and has(images, "Image: plain (on the website)"),
  images
)
ok(
  "a slideshow says where it is",
  has(text_of(render "!?!../Documents/1_x.json:960,540!?!"), "A slideshow is on the website (o)")
)
ok(
  "inline code is left alone",
  text_of(render "Use `<b>x</b> &amp; [a](javascript:x)` here.") == "Use `<b>x</b> &amp; [a](javascript:x)` here."
)

local HOSTILE = table.concat({
  "[click](javascript:alert(1)) [file](file:///etc/passwd) [data](data:text/html,x) [rel](../x) [vb](vbscript:x)",
  "[ok](https://example.com/a_(b)) [site](/problems/x/) <https://example.org> <javascript:alert(2)> <file:///x>",
  "&lt;javascript:alert(3)&gt; [enc](java&#115;cript:alert(4)) [a [nested] b](javascript:alert(5))",
  "[ref]: javascript:alert(6)",
  "[good]: https://example.net/",
  "> ```../../quoted",
  "> code",
  "> ```",
  "- ```lua",
  "  x = 1",
  "  ```",
  "vim: set ft=lua modeline :",
  "bidi \226\128\174 and zero\226\128\139width and esc \27[31m and c1 \194\155 and nul \0.",
}, "\n")
local hostile = render(HOSTILE)
local hostile_text = text_of(hostile)
ok(
  "only http and https links survive, LeetCode's own paths made whole",
  not has(hostile_text, "(javascript")
    and not has(hostile_text, "(file:")
    and not has(hostile_text, "(data:")
    and not has(hostile_text, "(../x)")
    and not has(hostile_text, "(vbscript")
    and not has(hostile_text, "<javascript")
    and not has(hostile_text, "<file")
    and not has(hostile_text, "[ref]:")
    and has(hostile_text, "[ok](https://example.com/a_%28b%29) [site]")
    and has(hostile_text, "[click] [file] [data] [rel] [vb]")
    and has(hostile_text, "[enc] [a [nested] b]\n")
    and has(hostile_text, "[site](https://leetcode.com/problems/x/)")
    and has(hostile_text, "<https://example.org>")
    and has(hostile_text, "[good]: https://example.net/"),
  hostile_text
)
ok(
  "control characters go, and invisible ones are spelled out",
  has(hostile_text, "bidi <U+202E> and zero<U+200B>width and esc [31m and c1  and nul .")
    and not hostile_text:find "[%z\1-\8\11-\31\127]",
  hostile_text
)
ok(
  "a fence inside a quote keeps only a language of ours, and one on a list marker's line is a code block",
  has(hostile_text, "> ```\n> code") and has(hostile_text, "-\n\n```\n  x = 1\n```") and hostile.blocks[1].name == "lua",
  hostile_text
)

-- What Neovim's own Markdown highlighting makes of the output: every link it sees leads to http or https, and
-- every language it would colour a code block as is one of ours.
local function tree_facts(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local parser = vim.treesitter.get_parser(buf, "markdown")
  parser:parse(true)
  local urls, fence_languages, errors = {}, {}, 0
  parser:for_each_tree(function(tree, ltree)
    local lang = ltree:lang()
    if tree:root():has_error() then errors = errors + 1 end
    local wanted = ({
      markdown = "(fenced_code_block (info_string (language) @language)) (link_reference_definition (link_destination) @url)",
      markdown_inline = "[(link_destination) (uri_autolink) (email_autolink)] @url",
    })[lang]
    if not wanted then return end
    local query = vim.treesitter.query.parse(lang, wanted)
    for id, node in query:iter_captures(tree:root(), buf) do
      local found = vim.treesitter.get_node_text(node, buf)
      if query.captures[id] == "url" then
        urls[#urls + 1] = found
      else
        fence_languages[#fence_languages + 1] = found
      end
    end
  end)
  return urls, fence_languages, errors
end
local urls, fence_languages = tree_facts(hostile.lines)
local bad_urls = vim.tbl_filter(
  function(url) return not untrusted.is_web_url((url:gsub("^<", ""):gsub(">$", ""))) end,
  urls
)
ok(
  ("tree-sitter finds links in the output (%d), and each leads to http or https"):format(#urls),
  #urls >= 3 and #bad_urls == 0,
  show(urls)
)
ok(
  "and no code block whose language is not one of ours",
  #vim.tbl_filter(function(name) return not languages.is_parser(name) end, fence_languages) == 0,
  show(fence_languages)
)
local all_urls, all_languages =
  tree_facts(vim.list_extend(vim.list_extend(vim.deepcopy(loaded.lines), escaped.lines), unknown.lines))
ok(
  "the same for the articles above",
  #vim.tbl_filter(function(url) return not untrusted.is_web_url((url:gsub("^<", ""):gsub(">$", ""))) end, all_urls) == 0
    and #vim.tbl_filter(function(name) return not languages.is_parser(name) end, all_languages) == 0
    and #all_languages >= 3,
  show { all_urls, all_languages }
)

local huge = render(("word "):rep(120 * 1024))
ok(
  "an article over 512 KiB is cut, and says so",
  huge.truncated and #text_of(huge) < 520 * 1024 and has(huge.lines[#huge.lines], "too long for this view"),
  #text_of(huge)
)
local started = vim.uv.hrtime()
render(("`"):rep(20000) .. ("<a "):rep(20000) .. ("[x]("):rep(20000) .. ("$"):rep(20000))
ok("a text made to be slow is not", (vim.uv.hrtime() - started) / 1e9 < 5, (vim.uv.hrtime() - started) / 1e9)
for _, odd in ipairs { "", "\n\n", "```", "$$", "<", "![](", "\\n", ("\\n"):rep(5) } do
  ok(("an odd article (%q) gives a document"):format(odd), type(render(odd).lines) == "table")
end

for tex, plain_text in pairs {
  ["O(n^2)"] = "O(n²)",
  ["O(n \\log n)"] = "O(n log n)",
  ["\\mathcal{O}(n \\cdot k)"] = "O(n · k)",
  ["a \\le b \\ne c"] = "a ≤ b ≠ c",
  ["\\frac{n}{2}"] = "n/2",
  ["\\frac{n+1}{2}"] = "(n+1)/2",
  ["\\sqrt{n}"] = "√n",
  ["x_{10} + y_1"] = "x₁₀ + y₁",
  ["2^{31} - 1"] = "2³¹ - 1",
  ["10^{-9}"] = "10^(-9)",
  ["\\lfloor n/2 \\rfloor"] = "⌊ n/2 ⌋",
  ["\\text{nums}[i] \\in S"] = "nums[i] ∈ S",
} do
  local got = text_of(render("$$" .. tex .. "$$"))
  ok(("the formula %s reads %s"):format(tex, plain_text), got == plain_text, got)
end
ok("a price is no formula", text_of(render "It costs $5 and $10 more.") == "It costs $5 and $10 more.")

----------------------------------------------------------------------------------------------------- layout
local NOW = 1764600000
for seconds, said in pairs {
  [5] = "just now",
  [180] = "3 min ago",
  [3700] = "1 hour ago",
  [7300] = "2 hours ago",
  [100000] = "yesterday",
} do
  ok(
    ("%d seconds ago reads %q"):format(seconds, said),
    layout.ago(NOW - seconds, NOW) == said,
    layout.ago(NOW - seconds, NOW)
  )
end
ok("more than a day but one: the date", layout.ago(NOW - 10 * 86400, NOW):match "^%d%d%d%d%-%d%d%-%d%d$" ~= nil)
ok(
  "counts as the website shortens them",
  layout.short_count(950) == "950" and layout.short_count(1234) == "1.2K" and layout.short_count(2400000) == "2.4M"
)

local EVIL = "%{system('x')} \226\128\174 [a](javascript:x)\nsecond line"
local rows, row_marks = layout.submission_rows({
  list.rows[1],
  { id = "2", status = 11, status_text = EVIL, lang = "weird\27lang", timestamp = NOW - 7300, pending = false },
  { id = "3", status_text = "Pending", timestamp = NOW - 5, pending = true },
}, NOW + 3600)
ok(
  "the rows of submissions: a mark, the verdict, the language, runtime, memory and when, in columns",
  rows[1]:match "^✓ Accepted%s+Python3%s+52 ms%s+17%.9 MB%s+1 hour ago$" ~= nil and #rows == 3,
  show(rows)
)
ok(
  "LeetCode's text in a row is one line, cut, without control characters",
  rows[2]:match "^✗ %%{system%('x'%)} <U%+202E> %[a%]%(javascript:x%)%s+weirdlang%s" ~= nil
    and not has(rows[2], "second"),
  rows[2]
)
ok(
  "a row is coloured by how it went",
  row_marks[1].group == "DiagnosticOk"
    and row_marks[3].group == "DiagnosticError"
    and row_marks[5].group == "DiagnosticWarn",
  show(row_marks)
)
local solution_rows =
  layout.solution_rows { solutions.rows[1], { id = "9", title = ("long "):rep(40) .. EVIL, votes = 3, tags = {} } }
ok(
  "the rows of solutions: votes, title, then who, views, when and its tags",
  solution_rows[1] == "▲ 1.2K   Hash map   someone · 2.4M views · 2023-08-01 · python3 array",
  solution_rows[1]
)
ok(
  "a long title is cut",
  has(solution_rows[2], "…") and vim.api.nvim_strwidth(solution_rows[2]) < 90,
  solution_rows[2]
)

local page = layout.submission(detail, "Wrong Answer", { "nums", "target" }, NOW + 60)
ok(
  "a failed submission's page: the verdict, the language and how far it got, what it failed at, its code",
  page.lines[1] == "## ✗ Wrong Answer"
    and page.lines[2]:match "^Python3 · 38 / 57 testcases passed · %d%d%d%d%-%d%d%-%d%d %d%d:%d%d %(1 min ago%)$" ~= nil
    and has(table.concat(page.lines, "\n"), "### Last executed input\n```\nnums = [3,3]\ntarget = 6\n```")
    and has(table.concat(page.lines, "\n"), "### Output\n```\n[0,0]\n```\n\n### Expected\n```\n[0,1]\n```")
    and has(table.concat(page.lines, "\n"), "### Code\n```python\nclass Solution:\n    pass\n```")
    and not has(table.concat(page.lines, "\n"), "Stdout")
    and not has(table.concat(page.lines, "\n"), "Runtime"),
  table.concat(page.lines, "\n")
)
ok(
  "with the input as LeetCode sent it, to use as a testcase",
  same(page.input, { "[3,3]", "6" }) and page.parser == "python"
)
local accepted = layout.submission(
  vim.tbl_extend("force", detail, { status = 10, last_input = false, output = false, expected = false }),
  "Accepted",
  nil,
  NOW
)
ok(
  "an accepted one: its runtime and memory, and how many it beats",
  has(table.concat(accepted.lines, "\n"), "**Runtime** `52 ms` · beats 87.3%  \n**Memory** `17.9 MB` · beats 45.1%  ")
    and accepted.lines[1] == "## ✓ Accepted",
  table.concat(accepted.lines, "\n")
)
local evil_page = layout.submission(
  vim.tbl_extend(
    "force",
    detail,
    { output = "```\n# heading\n[x](javascript:x)\n````", lang = EVIL, lang_name = false, runtime = EVIL }
  ),
  EVIL,
  nil,
  NOW
)
local evil_text = table.concat(evil_page.lines, "\n")
ok(
  "LeetCode's text is in a page only inside a fence that it cannot close, or as plain letters",
  evil_page.lines[1] == "## ✗ systemx U202E ajavascriptx"
    and evil_page.lines[2]:match "^systemx U%+202E aj · 38 / 57" ~= nil
    and has(evil_text, "`````\n```\n# heading\n[x](javascript:x)\n````\n`````"),
  evil_text
)
local evil_urls, evil_languages = tree_facts(evil_page.lines)
ok(
  "so that tree-sitter sees no link in it and no language but the code's",
  #evil_urls == 0 and same(evil_languages, {}),
  show { evil_urls, evil_languages }
)
local judged = vim.deepcopy(detail)
judged.status = nil
ok(
  "a submission still judged says so",
  has(table.concat(layout.submission(judged, nil, nil, NOW).lines, "\n"), "still judging")
)

harness.report()
