-- The programming languages of LeetCode's articles and submissions: its slug of each, the name it shows, the
-- other names a code block's label gives it, and the tree-sitter language that colours it. The one list a code
-- block's language is looked up in: a label that LeetCode or the author of a solution sent never names a parser
-- by itself. Pure Lua.
local M = {}

---@class user.leetcode.Language
---@field slug string LeetCode's
---@field name string as LeetCode shows it
---@field parser string the tree-sitter language (colours only where its parser is installed)
---@field names string[]? other names, lowered

---@type user.leetcode.Language[]
local LANGUAGES = {
  { slug = "python3", name = "Python3", parser = "python", names = { "py", "py3" } },
  { slug = "python", name = "Python", parser = "python", names = { "python2", "py2" } },
  { slug = "cpp", name = "C++", parser = "cpp", names = { "c++", "cc" } },
  { slug = "java", name = "Java", parser = "java" },
  { slug = "c", name = "C", parser = "c" },
  { slug = "csharp", name = "C#", parser = "c_sharp", names = { "c#", "cs" } },
  { slug = "javascript", name = "JavaScript", parser = "javascript", names = { "js" } },
  { slug = "typescript", name = "TypeScript", parser = "typescript", names = { "ts" } },
  { slug = "golang", name = "Go", parser = "go", names = { "go" } },
  { slug = "rust", name = "Rust", parser = "rust", names = { "rs" } },
  { slug = "kotlin", name = "Kotlin", parser = "kotlin", names = { "kt" } },
  { slug = "swift", name = "Swift", parser = "swift" },
  { slug = "ruby", name = "Ruby", parser = "ruby", names = { "rb" } },
  { slug = "php", name = "PHP", parser = "php" },
  { slug = "scala", name = "Scala", parser = "scala" },
  { slug = "dart", name = "Dart", parser = "dart" },
  { slug = "elixir", name = "Elixir", parser = "elixir" },
  { slug = "erlang", name = "Erlang", parser = "erlang" },
  { slug = "racket", name = "Racket", parser = "racket" },
  { slug = "mysql", name = "MySQL", parser = "sql", names = { "sql", "mssql", "oraclesql", "postgresql" } },
  { slug = "bash", name = "Bash", parser = "bash", names = { "sh", "shell" } },
}

local by_name = {}
for _, language in ipairs(LANGUAGES) do
  by_name[language.slug] = language
  by_name[language.name:lower()] = language
  for _, name in ipairs(language.names or {}) do
    by_name[name] = language
  end
end

--- The language LeetCode or a code block's label calls `name` (a slug, a shown name or another known name, in
--- any case), or nil for a name that is none.
---@param name any
---@return user.leetcode.Language?
function M.find(name)
  if type(name) ~= "string" then return nil end
  return by_name[vim.trim(name):lower()]
end

--- Whether `parser` is the tree-sitter language of one of the languages: what a code block may be coloured as.
---@param parser string
---@return boolean
function M.is_parser(parser)
  return vim.iter(LANGUAGES):any(function(language) return language.parser == parser end)
end

return M
