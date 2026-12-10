-- <Leader>Ac in the editor `git commit` opens (COMMIT_EDITMSG): write the commit's message with the AI chosen
-- with <Leader>As, into the buffer as the model writes it, above git's comment lines. `u` takes it out again;
-- the key again writes another one (or cancels the one being written).
-- The instructions are written for a small model, which follows a rule it is given and judges badly. What
-- can be worked out here is therefore told to it as a fact: how much to write, from the size of the change
-- (`measure`, `tier_of`), the form of the first line, from the repository's recent subjects (`style_of`), and
-- the type of a commit whose files are all of one kind (`kind_of`). docs/commit-messages.md has the conventions
-- the instructions come from and what was measured.
local M = {}

-- The lengths asked for are below the ones accepted (72, git's width for a message): a small model overruns
-- what it is asked for by some characters. `{Verb}` is written in the case the repository writes it in.
local instructions = [[
You write the message of a git commit. You are given the changed files, recent commit subjects of the repository and the diff of the whole commit.

The first line is the subject. It names the main change of the whole commit, not one file of it.
- When code changed together with its tests, documentation or configuration, the main change is the one in the code.
%s
- Use the base form of the verb, as in an order: "{Add}", not "{Added}", "{Adds}" or "{Adding}".
- Choose the verb by what the diff shows: {Add} for something new, {Remove} for something deleted, {Fix} for wrong behaviour made right, {Rename} for a new name, {Move} for a new place, {Change} or {Replace} for behaviour made different, {Document} when only documentation or comments changed.
- After the verb, name the thing that changed with words from the diff: a function, an option, a key, a command, a section. "{Fix} bug" and "{Update} code" name nothing.
- At most 60 characters. No period at the end.

Write only what the "+" and "-" lines show:
- Do not guess a reason or a benefit. Never write "improve", "ensure", "for clarity" or "comprehensive".
- Never mention a file that is not among the changed files.]]

-- What goes below the first line per size of change: how many `bullets`; `label` is its name in the note.
local tiers = {
  small = { label = "one-line" },
  medium = { label = "short", bullets = "2 or 3" },
  large = { label = "detailed", bullets = "3 to 5" },
}

local body_instructions = [[


Below the subject: a blank line, then %s bullets.
- Each bullet starts with "- " and a verb in base form, and names one part of the change that the subject leaves out.
- Each bullet is one short line of at most 60 characters.
- Edits to several files that serve one purpose are one bullet. Never start a bullet with a file name.]]

--- The files of `git diff --numstat`: a list of { path, lines }, the lines being added plus removed, and nil
--- for a binary file.
local function changed_files(numstat)
  local files = {}
  for line in (numstat or ""):gmatch "[^\n]+" do
    local added, removed, path = line:match "^(%S+)\t(%S+)\t(.+)"
    if added then
      files[#files + 1] =
        { path = path, lines = added ~= "-" and (tonumber(added) or 0) + (tonumber(removed) or 0) or nil }
    end
  end
  return files
end

--- The size of a change: { files, lines } of `files` (from `changed_files`). A file without changed lines (a
--- rename, a mode change) does not count; a binary file counts as a file.
local function measure(files)
  local count, lines = 0, 0
  for _, file in ipairs(files) do
    if file.lines ~= 0 then
      count, lines = count + 1, lines + (file.lines or 0)
    end
  end
  return { files = count, lines = lines }
end

--- "small", "medium" or "large" for a size.
-- Thresholds from this repository's history: small commits are 2-19 lines in 1-2 files, large ones 400+.
-- Many files only make a change large when they hold enough lines.
local function tier_of(size)
  if size.lines <= 10 or (size.files <= 2 and size.lines <= 40) then return "small" end
  if size.lines >= 300 or (size.files >= 6 and size.lines >= 100) then return "large" end
  return "medium"
end

-- A commit whose files are all of one kind has that type, whatever the diff reads like (a changelog entry
-- about a fix is not a fix): `type` in Conventional Commits, `what` the instructions call the files, and the
-- patterns one of which the path of every file matches.
local kinds = {
  {
    type = "docs",
    what = "documentation",
    paths = { "%.md$", "%.rst$", "%.adoc$", "^docs?/", "/docs?/", "^README", "/README" },
  },
  {
    type = "test",
    what = "tests",
    paths = { "^tests?/", "/tests?/", "^spec/", "/spec/", "_test%.%w+$", "_spec%.%w+$", "%.test%.%w+$", "%.spec%.%w+$" },
  },
  {
    type = "ci",
    what = "CI configuration",
    paths = { "^%.github/workflows/", "^%.gitlab%-ci%.yml$", "^%.circleci/" },
  },
}

--- The entry of `kinds` that every one of `files` (from `changed_files`) is of, or nil.
local function kind_of(files)
  local function is(file, kind)
    for _, pattern in ipairs(kind.paths) do
      if file.path:find(pattern) then return true end
    end
    return false
  end
  for _, kind in ipairs(kinds) do
    local all = #files > 0
    for _, file in ipairs(files) do
      all = all and is(file, kind)
    end
    if all then return kind end
  end
end

-- The types of Conventional Commits (conventionalcommits.org, with the list of Angular's convention)
local conventional_types =
  { "feat", "fix", "docs", "style", "refactor", "perf", "test", "build", "ci", "chore", "revert" }

--- How a repository writes its subjects, out of its recent ones (`log`, a subject per line): { form, capital }.
--- `form` is "type" for Conventional Commits ("fix(scope): ..."), "area" for another word and a colon
--- ("errgroup: ...", as git, Linux and Go write them) and "plain" for a sentence alone. A form counts when more
--- than half of the subjects have it. `capital` says whether the sentence starts with a capital letter in the
--- subjects of that form: those of another form do not have a say. Without subjects the style is that of
--- git's own messages: plain, with a capital letter.
local function style_of(log)
  local subjects = vim.split(log, "\n", { trimempty = true })
  local typed, prefixed = 0, 0
  -- how many more sentences start with a capital letter than with a small one: after a prefix, and without one
  local capitals = { [true] = 0, [false] = 0 }
  for _, subject in ipairs(subjects) do
    local sentence = subject:match "^[^%s:]+: (.*)"
    if sentence then
      prefixed = prefixed + 1
      local word = subject:match "^(%l+)%b()!?: " or subject:match "^(%l+)!?: "
      if vim.list_contains(conventional_types, word) then typed = typed + 1 end
    end
    local first = (sentence or subject):sub(1, 1)
    local after_prefix = sentence ~= nil
    if first:find "%u" then
      capitals[after_prefix] = capitals[after_prefix] + 1
    elseif first:find "%l" then
      capitals[after_prefix] = capitals[after_prefix] - 1
    end
  end
  local half = #subjects / 2
  local form = typed > half and "type" or prefixed > half and "area" or "plain"
  return { form = form, capital = capitals[form ~= "plain"] >= 0 }
end

--- The instructions for the form of the subject of the changes `c` (from `collect`).
local function subject_form(c)
  local verb = "starts with a verb, " .. (c.style.capital and "with a capital letter" or "in lowercase")
  if c.style.form == "type" then
    local type_rule = c.kind and ('type is "%s": this commit changes only %s.'):format(c.kind.type, c.kind.what)
      or "type is the kind of change: fix when wrong behaviour is made right, feat when something new is added, "
        .. "refactor when the behaviour stays the same, docs for documentation only, test for tests only, "
        .. "build for build files or dependencies, ci for CI configuration, chore for other upkeep."
    return table.concat({
      '- Its form is "type(scope): summary", like the recent subjects.',
      "- " .. type_rule,
      "- scope is the part of the project that changed, in one word, as the recent subjects name it. "
        .. 'When no part fits, write "type: summary".',
      ("- summary %s."):format(verb),
    }, "\n")
  end
  if c.style.form == "area" then
    return table.concat({
      '- Its form is "area: summary", like the recent subjects.',
      "- area is the package, directory or component that changed, named the way the recent subjects name it.",
      ("- summary %s."):format(verb),
    }, "\n")
  end
  return ('- It %s: "{Add} ...", "{Fix} ...". No prefix before the verb.'):format(verb)
end

-- What fits a context of 8k tokens next to the instructions, the answer and a second answer when the first is
-- asked for again (a diff takes a token per 2.6 characters at worst, of those measured); a model with a large
-- context takes far more
local function max_prompt_chars() return require("user.ai").small_context() and 16000 or 300000 end
-- generated files: they are in the summary of changed files, their content only crowds out the real changes
local noise = { ":(exclude)*.lock", ":(exclude)*-lock.json", ":(exclude)*.lock.json", ":(exclude)*.min.js" }

local function notify(msg, level) vim.notify(msg, level or vim.log.levels.INFO, { title = "Commit message" }) end

local function git(dir, args)
  -- The repository may be someone else's: switch off what its configuration can make git run (fsmonitor,
  -- gpg through showSignature; external diff and textconv at the diff calls). A `filter` still runs.
  local cmd = vim.list_extend({ "git", "-c", "core.fsmonitor=false", "-c", "log.showSignature=false", "-C", dir }, args)
  local res = vim.system(cmd, { text = true }):wait()
  return res.code == 0 and vim.trim(res.stdout or "") or nil
end

local function is_commit_buffer(bufnr)
  return vim.bo[bufnr].filetype == "gitcommit" and vim.fs.basename(vim.api.nvim_buf_get_name(bufnr)) == "COMMIT_EDITMSG"
end

--- The lines of a commit buffer before git's comments (the message typed so far) and how many there are.
local function message_lines(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local count = #lines
  for i, line in ipairs(lines) do
    if line:find "^#" then
      count = i - 1
      break
    end
  end
  return vim.list_slice(lines, 1, count), count
end

--- A diff that is too long, cut down so that every file is still in it: small files whole, and the long ones
--- share what is left (cutting the end off instead would leave the last files of the commit out entirely).
local function fit(diff, max)
  if #diff <= max then return diff, false end
  local files = vim.split("\n" .. diff, "\ndiff --git ", { plain = true })
  table.remove(files, 1)
  local order = {}
  for i in ipairs(files) do
    files[i] = "diff --git " .. files[i]
    order[i] = i
  end
  table.sort(order, function(a, b) return #files[a] < #files[b] end)
  local left = max
  for n, i in ipairs(order) do
    local share = math.floor(left / (#order - n + 1))
    if #files[i] > share then
      files[i] = files[i]:sub(1, share):gsub("\n[^\n]*$", "") .. "\n[... the rest of this file's diff is left out ...]"
    end
    left = math.max(left - #files[i], 0)
  end
  return table.concat(files, "\n"), true
end

--- The changes the commit of the COMMIT_EDITMSG buffer `bufnr` makes: { stat, diff, log, truncated, size,
--- tier, style, kind }, or nil and the reason there are none.
local function collect(bufnr)
  -- COMMIT_EDITMSG is in the git directory, which is not part of the work tree (and that of a worktree or
  -- submodule is somewhere else entirely): git started the editor in the repository
  local root = git(vim.fn.getcwd(), { "rev-parse", "--show-toplevel" })
  local git_dir = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr))
  if not root and vim.fs.basename(git_dir) == ".git" then
    root = git(vim.fs.dirname(git_dir), { "rev-parse", "--show-toplevel" })
  end
  if not root then return nil, "Not in a git repository" end

  -- What is being committed is the index (git points GIT_INDEX_FILE at the right one for `commit -a` and
  -- `commit <paths>`). With --amend the buffer starts with the message of HEAD, and the commit replaces it.
  local base = { "diff", "--no-ext-diff", "--staged", "--no-textconv" }
  local typed = vim.trim(table.concat(message_lines(bufnr), "\n"))
  if typed ~= "" and typed == git(root, { "log", "-1", "--format=%B" }) and git(root, { "rev-parse", "HEAD~1" }) then
    table.insert(base, "HEAD~1")
  end
  local stat = git(root, vim.list_extend(vim.deepcopy(base), { "--stat" }))
  if not stat or stat == "" then return nil, "Nothing is staged for this commit" end
  local function without_noise(option)
    return git(root, vim.list_extend(vim.list_extend(vim.deepcopy(base), { option, "--" }), noise))
  end
  -- (the subject of a merge is git's wording, not the repository's)
  local log = git(root, { "log", "-8", "--no-merges", "--format=%s" }) or ""
  -- the file list grows with the commit: the diff gets what it and the subjects leave of the budget
  local diff, truncated = fit(without_noise "--patch" or "", math.max(max_prompt_chars() - #stat - #log, 2000))
  local files = changed_files(without_noise "--numstat")
  local size = measure(files)
  return {
    stat = stat,
    diff = diff,
    truncated = truncated,
    log = log,
    size = size,
    tier = tier_of(size),
    style = style_of(log),
    kind = kind_of(files),
  }
end

--- The instructions for the changes `c` (from `collect`).
local function system(c)
  local bullets = tiers[c.tier].bullets
  local parts = { instructions:format(subject_form(c)) }
  if bullets then
    parts[#parts + 1] = body_instructions:format(bullets)
    if c.tier == "large" then parts[#parts + 1] = "\n- Leave out minor edits (formatting, comments, renames)." end
  else
    parts[#parts + 1] = "\n\nThis is a small change: write the subject only, nothing below it."
  end
  parts[#parts + 1] = "\n\nReply with the commit message only: no code block, no explanation."
  local text = table.concat(parts)
  return (text:gsub("{(%a+)}", function(verb) return c.style.capital and verb or verb:lower() end))
end

--- `text` from the repository as a fenced block, the fence longer than any run of backticks in the text.
local function block(text, info)
  local longest = 2
  for run in text:gmatch "`+" do
    longest = math.max(longest, #run)
  end
  local fence = ("`"):rep(longest + 1)
  return { fence .. (info or ""), text, fence }
end

--- The user message for the changes `c` (from `collect`).
local function prompt(c)
  local parts = { "Write the commit message for these changes.", "", "Changed files:" }
  vim.list_extend(parts, block(c.stat))
  if c.log ~= "" then
    vim.list_extend(parts, {
      "",
      -- (a small model takes a prefix or an "Added" from a single one of them over the instructions)
      c.style.form == "plain"
          and "Recent commit subjects in this repository (do not copy a prefix or a past tense from them):"
        or "Recent commit subjects in this repository, for the style:",
    })
    vim.list_extend(parts, block(c.log))
  end
  vim.list_extend(parts, {
    "",
    c.truncated and "The diff (long files are cut short; the file list above is complete):" or "The diff:",
  })
  vim.list_extend(parts, block(c.diff, "diff"))
  -- said again after the diff: what a small model read last is what it follows
  local subject = ({
    type = ('the subject as "%s(scope): summary"'):format(c.kind and c.kind.type or "type"),
    area = 'the subject as "area: summary"',
    plain = "the subject, whose first word is a verb with nothing before it",
  })[c.style.form] .. ", at most 60 characters"
  local bullets = tiers[c.tier].bullets
  vim.list_extend(parts, {
    "",
    bullets and ("Format: %s, a blank line, then %s short bullets."):format(subject, bullets)
      or ("Format: one line only, %s."):format(subject),
  })
  return table.concat(parts, "\n")
end

--- The message out of the model's answer (also a partial one, while it is being written): without code
--- fences or surrounding blank lines.
local function clean(text)
  text = text:gsub("\r", "")
  local lines = vim.split(vim.trim(text), "\n", { plain = true })
  if lines[1]:find "^```" then table.remove(lines, 1) end
  if lines[#lines] and lines[#lines]:find "^```%s*$" then table.remove(lines) end
  local out = {}
  for _, line in ipairs(lines) do
    line = line:gsub("%s+$", ""):gsub("^%* ", "- "):gsub("^• ", "- ")
    -- no blank line at the start, and one at most between two lines
    if line ~= "" or (#out > 0 and out[#out] ~= "") then out[#out + 1] = line end
  end
  if out[#out] == "" then table.remove(out) end
  if #out == 0 then out[1] = "" end
  -- git wants a blank line between the subject and the body
  if out[2] and out[2] ~= "" then table.insert(out, 2, "") end
  return out
end

--- `subject` with the bullets out of `lines` below it: for an answer that was asked for the bullets alone.
--- Whatever else it holds (the first line again, a remark) is dropped; without bullets it is the subject alone.
local function with_body(subject, lines)
  local out = { subject }
  for _, line in ipairs(lines) do
    if line:find "^%- %S" then
      if #out == 1 then out[2] = "" end
      out[#out + 1] = line
    elseif #out > 1 and line:find "^%s+%S" then
      out[#out + 1] = line -- a wrapped bullet
    end
  end
  return out
end

--- What to ask for when the first answer does not have the form its tier calls for, and whether that asks for
--- the bullets alone (the first line is kept); nil when the answer is fine.
local function retry_prompt(lines, tier)
  local bullets = tiers[tier].bullets
  -- a commit with many changes tempts the model to list them all in the first line
  local length = vim.fn.strchars(lines[1])
  if length > 72 then
    if not bullets then
      return (
        "The first line is %d characters long. Rewrite the message as one line of at most 60 characters "
        .. "that names the main change."
      ):format(length),
        false
    end
    return (
      "The first line is %d characters long. Rewrite the message: a first line of at most 60 characters that "
      .. "names the main change, a blank line, then %s short bullets for the parts of the change."
    ):format(length, bullets),
      false
  end
  -- The first line alone for a larger change. Asking to "keep the first line and add bullets" gets the bullets
  -- without the line as often as not: ask for the bullets only and put them below the line here.
  if bullets and lines[1] ~= "" and not lines[2] then
    return (
      'Now write only the bullets that go below that line: %s bullets starting with "- ", one part of the '
      .. "change each, at most 60 characters. Do not repeat the first line."
    ):format(bullets),
      true
  end
end

local writing = {} -- bufnr -> the request that is running for it

--- Write the message for the changes `found` into their COMMIT_EDITMSG buffer, as the model writes it.
local function write(bufnr, found)
  local ai = require "user.ai"
  local request = {
    system = system(found),
    messages = { { role = "user", content = prompt(found) } },
    -- (the providers: a ceiling, not a target. A model's thinking counts towards it, and a low one can end
    -- the answer before any text)
    max_tokens = ai.small_context() and 320 or 16000,
  }

  local stream = require "user.ai.stream"
  -- replaces what is above git's comments: an earlier attempt, or the empty line git starts with
  local _, count = message_lines(bufnr)
  local comments_follow = count < vim.api.nvim_buf_line_count(bufnr)
  local region = stream.region(bufnr, 0, count)
  local first -- the first answer's lines, once a second one is asked for
  local subject -- its first line, while the second answer is the bullets alone
  local function message(text) return subject and with_body(subject, clean(text)) or clean(text) end
  local function show(lines)
    if lines[1] == "" then return end -- nothing yet: the buffer stays as it is
    lines = vim.list_slice(lines)
    if comments_follow then lines[#lines + 1] = "" end
    region:set(lines)
  end

  local size = found.size
  -- (generated files are not measured: a commit of nothing else has no size to name)
  local measured = size.files == 0 and ""
    or (" (%d file%s, %d line%s)"):format(
      size.files,
      size.files == 1 and "" or "s",
      size.lines,
      size.lines == 1 and "" or "s"
    )
  notify(
    ("Writing a %s message for this commit%s with %s... (<Leader>Ac cancels)"):format(
      tiers[found.tier].label,
      measured,
      ai.label()
    )
  )
  local function send()
    local handle
    handle = ai.chat(request, function(text) show(message(text)) end, function(answer, info)
      writing[bufnr] = nil
      if not vim.api.nvim_buf_is_loaded(bufnr) then return end -- the commit was closed meanwhile
      local lines = message(answer)
      local kept -- why the first answer stands, when the second one brought nothing
      if first then
        if info.error then
          kept = "asking again failed: " .. info.error
        elseif lines[1] == "" or (subject and not lines[2]) then
          kept = subject and "the model added no bullets" or "the model gave no shorter message"
        end
        if kept then
          lines, info = first, {}
        elseif not subject and not lines[2] and tiers[found.tier].bullets then
          lines = with_body(lines[1], first) -- rewritten as the first line alone: the bullets it had stay
        end
      elseif not info.error then
        -- Not the form the size of the change calls for: ask once more, with the rest of the conversation
        -- (the diff is already evaluated, so this takes a few seconds).
        local again, bullets_only = retry_prompt(lines, found.tier)
        if again then
          first, subject = lines, bullets_only and lines[1] or nil
          vim.list_extend(
            request.messages,
            { { role = "assistant", content = answer }, { role = "user", content = again } }
          )
          return send()
        end
      end
      if not info.error then show(lines) end -- (also puts the first answer back)
      region:release()
      if info.error then return notify("Request failed: " .. info.error, vim.log.levels.ERROR) end
      if lines[1] == "" then return notify("The model gave no message", vim.log.levels.WARN) end
      for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
        vim.api.nvim_win_set_cursor(win, { 1, 0 })
      end
      local notes = {}
      if kept then notes[#notes + 1] = "kept the first answer, " .. kept end
      if vim.fn.strchars(lines[1]) > 72 then notes[#notes + 1] = "the first line is long" end
      if info.done_reason == "length" then notes[#notes + 1] = "it was cut off at the length limit" end
      if found.truncated then notes[#notes + 1] = "the diff was long: check that nothing is missing" end
      notify(
        #notes == 0 and "Done" or ("Done (%s)"):format(table.concat(notes, "; ")),
        (kept or info.done_reason == "length") and vim.log.levels.WARN or vim.log.levels.INFO
      )
    end)
    -- pressing the key again: while the second answer is being written, the first one comes back
    writing[bufnr] = {
      cancel = function()
        handle.cancel()
        if first then show(first) end
        region:release()
      end,
    }
  end
  send()
end

--- <Leader>Ac
function M.open()
  local bufnr = vim.api.nvim_get_current_buf()
  if writing[bufnr] then
    writing[bufnr].cancel()
    writing[bufnr] = nil
    return notify "Cancelled"
  end
  if not is_commit_buffer(bufnr) then
    return notify(
      "No commit is being written here: start one first (<Leader>gc in the file tree, or `git commit`).",
      vim.log.levels.WARN
    )
  end
  local found, reason = collect(bufnr)
  if not found then return notify(reason, vim.log.levels.WARN) end
  write(bufnr, found)
end

return M
