-- A view of an article (an editorial, a community solution): its Markdown (markdown.lua) with what a buffer
-- adds to it, a box around each code block with its languages above it and a line across for a rule, and the
-- keys of its code blocks: c copies one, C picks the language they are shown in.
local languages = require "user.leetcode.pane.languages"
local markdown = require "user.leetcode.pane.markdown"
local pane = require "user.leetcode.pane"
local untrusted = require "user.leetcode.untrusted"

local M = {}

local NS = vim.api.nvim_create_namespace "user_leetcode_article"
local HINT = "c copy code · C code language · gx open link · "
local RULE = ("─"):rep(200)

-- The language picked with C for every article, until :Leet exit.
local chosen ---@type string?

---@class user.leetcode.pane.Article
---@field key string
---@field id "editorial"|"solutions"
---@field item boolean?
---@field title string LeetCode's
---@field about string? a line under the title: words of ours
---@field text string LeetCode's Markdown
---@field lang string the solution's language, which code is shown in where a block has it
---@field codes table<string, user.leetcode.CodeOfLanguage[]|false>? the embedded code blocks (markdown.lua)
---@field codes_reason string?
---@field hint string the view's keys besides the article's
---@field back fun()?
---@field reload fun()
---@field website fun()
---@field redraw fun() shows the view again, built anew

-- The block of `doc` the line `line` is in, or the nearest one below it.
local function block_at(doc, line)
  return vim.iter(doc.blocks):find(function(block) return line <= block.last + 1 end)
end

local function copy(block)
  vim.fn.setreg(vim.v.register, block.code)
  local count = block.last - block.first + 1
  -- (a language that languages.lua knows: any other name is LeetCode's text)
  local known = block.lang and languages.find(block.lang)
  pane.tell(("copied the %scode (%d lines)."):format(known and known.name .. " " or "", count), vim.log.levels.INFO)
end

local function pick_language(block, redraw)
  if #block.slugs < 2 then return pane.tell "this code block has one language." end
  vim.ui.select(block.slugs, {
    prompt = "Show code in",
    format_item = function(slug) return languages.find(slug).name end,
  }, function(slug)
    if not slug then return end
    chosen = slug
    redraw()
  end)
end

--- The view of an article, and its document.
---@param article user.leetcode.pane.Article
---@return user.leetcode.pane.View
---@return user.leetcode.pane.Document
function M.view(article)
  -- The title is LeetCode's text as the article is: it goes the same way.
  local title = untrusted.one_line(untrusted.strip_controls(article.title), 300)
  local lines = markdown.render("# " .. (title ~= "" and title or "Untitled")).lines
  if article.about then vim.list_extend(lines, { "", article.about }) end
  local about_row = #lines - 1
  lines[#lines + 1] = ""
  local shift = #lines
  local doc = markdown.render(article.text, {
    lang = article.lang,
    chosen = chosen,
    codes = article.codes,
    codes_reason = article.codes_reason,
  })
  vim.list_extend(lines, doc.lines)

  -- The block at the cursor of the view, which is in the current window when one of its keys is pressed.
  local function with_block(act)
    return function()
      local row = pane.row(vim.api.nvim_get_current_tabpage())
      local block = row and block_at(doc, row - shift)
      if not block then return pane.tell "no code block at or below the cursor." end
      act(block)
    end
  end

  ---@type user.leetcode.pane.View
  local view = {
    key = article.key,
    id = article.id,
    item = article.item,
    hint = HINT .. article.hint,
    lines = lines,
    marks = article.about and { { row = about_row, col = 0, end_col = -1, group = "Comment", over = true } } or nil,
    markdown = true,
    back = article.back,
    reload = article.reload,
    website = article.website,
    keys = {
      c = { with_block(copy), desc = "Copy the code block" },
      C = {
        with_block(function(block) pick_language(block, article.redraw) end),
        desc = "Show code in another language",
      },
    },
    decorate = function(buf, offset)
      local first = offset + shift
      for _, block in ipairs(doc.blocks) do
        local label = #block.others > 0 and ("%s · also %s"):format(block.name, table.concat(block.others, ", "))
          or block.name
        -- (above the first line of code, not the fence's: Markdown's highlighting hides that line and what is
        -- attached to it; a block without code has its closing fence there)
        vim.api.nvim_buf_set_extmark(buf, NS, first + block.first - 1, 0, {
          virt_lines = { { { label, "Comment" } } },
          virt_lines_above = true,
        })
        for line = block.first, block.last do
          vim.api.nvim_buf_set_extmark(buf, NS, first + line - 1, 0, { line_hl_group = "ColorColumn" })
        end
      end
      for _, line in ipairs(doc.rules) do
        vim.api.nvim_buf_set_extmark(buf, NS, first + line - 1, 0, {
          virt_text = { { RULE, "Comment" } },
          virt_text_pos = "overlay",
        })
      end
    end,
  }
  return view, doc
end

--- Forgets the language picked.
function M.reset() chosen = nil end

return M
