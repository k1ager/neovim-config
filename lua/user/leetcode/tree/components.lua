-- The parts of a problem's row in the LeetCode view. neo-tree's common components (indent, name) serve the other
-- rows.
local common = require "neo-tree.sources.common.components"
local get_icon = require("astroui").get_icon
local plugin = require "user.leetcode.plugin"

local M = {}

--- The mark of the problem of the tab the view is in, and a blank of the same width on the other rows.
function M.marker(_, node)
  local mark = get_icon "Selected"
  if node.extra.current then return { text = mark, highlight = "NeoTreeRootName" } end
  return { text = (" "):rep(vim.api.nvim_strwidth(mark)) }
end

function M.status(_, node)
  local icon, hl = plugin.status_display(node.extra.status, node.extra.paid_only)
  return { text = icon, highlight = hl }
end

function M.language(_, node)
  local icon, hl = plugin.language_display(node.extra.lang)
  return { text = icon, highlight = hl }
end

--- "<id>. <title>", in the colour of the problem's difficulty when it is known.
function M.title(_, node)
  local difficulty = node.extra.difficulty
  return { text = node.name, highlight = difficulty and plugin.difficulty_hl(difficulty) or "NeoTreeFileName" }
end

return vim.tbl_deep_extend("force", common, M)
