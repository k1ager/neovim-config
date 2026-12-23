-- Signature help for the call at the cursor in normal mode: <Leader>lh and gK. `vim.lsp.buf.signature_help()` asks at
-- the cursor alone, and basedpyright answers only between the parentheses of a call (neither it nor gopls inside a
-- string): a position without an answer is followed by the two at the `(` of the call, and no answer at all is said.
local M = {}

local METHOD = "textDocument/signatureHelp"
local LINES_ABOVE = 30 -- how far above the cursor the `(` of a call is looked for
local ns = vim.api.nvim_create_namespace "user.signature_help"

--- The `(` of the call the cursor is at: the one that follows the word under the cursor, else the nearest one
--- before the cursor that is still open. Brackets in strings and comments count like any other, and a `(` need
--- not be a call's: the server is asked, and has the last word.
---@param buf integer
---@param row integer 0-based
---@param col integer 0-based byte column
---@return integer? row, integer? col of the `(`, 0-based
local function call_paren(buf, row, col)
  local first_row = math.max(0, row - LINES_ABOVE)
  local lines = vim.api.nvim_buf_get_lines(buf, first_row, row + 1, false)
  local _, paren = lines[#lines]:find("^[%w_]*%(", col + 1)
  if paren then return row, paren - 1 end

  lines[#lines] = lines[#lines]:sub(1, col)
  local closed = 0
  for index = #lines, 1, -1 do
    local line = lines[index]
    for at = #line, 1, -1 do
      local char = line:sub(at, at)
      if char == ")" or char == "]" or char == "}" then
        closed = closed + 1
      elseif closed > 0 and (char == "(" or char == "[" or char == "{") then
        closed = closed - 1
      elseif char == "(" then
        return first_row + index - 1, at - 1
      end
    end
  end
end

--- Where to ask, best first: the cursor, then just inside and just before the `(` of the call it is at.
---@return [integer, integer][] positions 0-based row and byte column
local function positions_to_ask(buf, row, col)
  local positions = { { row, col } }
  local paren_row, paren_col = call_paren(buf, row, col)
  if paren_row then
    for _, position in ipairs { { paren_row, paren_col + 1 }, { paren_row, paren_col } } do
      if position[1] ~= row or position[2] ~= col then positions[#positions + 1] = position end
    end
  end
  return positions
end

---@param help lsp.SignatureHelp
---@param client vim.lsp.Client the one that answered
---@param at_cursor boolean whether the cursor's own position was asked
local function open_float(buf, help, client, at_cursor)
  local triggers = vim.tbl_get(client.server_capabilities, "signatureHelpProvider", "triggerCharacters")
  local lines, active_parameter =
    vim.lsp.util.convert_signature_help_to_markdown_lines(help, vim.bo[buf].filetype, triggers)
  assert(lines, "a signature help with a signature has lines")
  -- the float of AstroLSP's own signature help, so that both look and close alike
  local options = vim.deepcopy(require("astrolsp").config.defaults.signature_help or {})
  local float_buf = vim.lsp.util.open_floating_preview(lines, "markdown", options)
  -- the active parameter is the one at the position asked: elsewhere it says nothing about the cursor
  if active_parameter and at_cursor then
    local from, to = { active_parameter[1], active_parameter[2] }, { active_parameter[3], active_parameter[4] }
    vim.hl.range(float_buf, ns, "LspSignatureActiveParameter", from, to)
  end
end

--- Shows the signature of the call at the cursor in a float, or says that the servers have none.
function M.show()
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_cursor(win)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local positions = positions_to_ask(buf, cursor[1] - 1, cursor[2])

  local function unchanged()
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_get_current_win() ~= win then return false end
    if vim.api.nvim_win_get_buf(win) ~= buf or vim.api.nvim_buf_get_changedtick(buf) ~= tick then return false end
    return vim.deep_equal(vim.api.nvim_win_get_cursor(win), cursor)
  end

  local function ask(index)
    local position = positions[index]
    if not position then return vim.notify("No signature help at the cursor", vim.log.levels.INFO) end
    local row, col = position[1], position[2]
    local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
    local function params(client)
      return {
        textDocument = vim.lsp.util.make_text_document_params(buf),
        position = { line = row, character = vim.str_utfindex(line, client.offset_encoding, col) },
      }
    end
    vim.lsp.buf_request_all(buf, METHOD, params, function(results)
      if not unchanged() then return end -- the answer is to a question that is no longer asked
      for client_id, response in pairs(results) do
        local help, client = response.result, vim.lsp.get_client_by_id(client_id)
        if client and help and help.signatures and help.signatures[1] then
          return open_float(buf, help, client, index == 1)
        end
      end
      ask(index + 1)
    end)
  end
  ask(1)
end

return M
