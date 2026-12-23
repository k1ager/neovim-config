-- Signature help inside the whole configuration (lua/plugins/astrolsp.lua): <Leader>lh and gK show the signature
-- of the call at the cursor, <Leader>uG switches the ghost text and the inlay hints together, <M-s> inserts the
-- ghost text.
--   bash tests/run.sh signature_help
-- Run it after changing those files and after an update of Neovim, AstroNvim or LuaSnip: the float is made of
-- Neovim's own parts, AstroLSP maps the keys when a server attaches, and LuaSnip expands the ghost text.

local harness = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/harness.lua")
harness.whole_config()
local ok = harness.ok

local function press(keys) vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false) end
local function wait_for(what, cond) assert(vim.wait(5000, cond, 20), "timed out waiting for " .. what) end

local SIGNATURE = {
  label = "greet(name, loud=False, times=1)",
  parameters = { { label = "name" }, { label = "loud=False" }, { label = "times=1" } },
}

local answers = {} -- "row:character" -> the active parameter there; ["*"] answers everywhere
local asked = {} -- every position asked, as "row:character"

--- A language server inside Neovim that knows signature help, and has inlay hints that are none.
local function stand_in(dispatchers)
  local closing, request_id = false, 0
  local function result_of(method, params)
    if method == "initialize" then
      return {
        capabilities = { signatureHelpProvider = { triggerCharacters = { "(", "," } }, inlayHintProvider = true },
      }
    elseif method == "textDocument/signatureHelp" then
      local position = ("%d:%d"):format(params.position.line, params.position.character)
      asked[#asked + 1] = position
      local active = answers[position] or answers["*"]
      return active and { signatures = { SIGNATURE }, activeSignature = 0, activeParameter = active } or nil
    end
  end
  return {
    request = function(method, params, callback)
      request_id = request_id + 1
      vim.schedule(function() callback(nil, result_of(method, params)) end)
      return true, request_id
    end,
    notify = function(method)
      if method == "exit" then dispatchers.on_exit(0, 0) end
      return true
    end,
    is_closing = function() return closing end,
    terminate = function() closing = true end,
  }
end

local function floats()
  return vim.tbl_filter(
    function(win) return vim.api.nvim_win_get_config(win).relative ~= "" end,
    vim.api.nvim_list_wins()
  )
end
local function float_text(win)
  return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "|")
end
local function marks_of(buf, namespace)
  local id = vim.api.nvim_get_namespaces()[namespace]
  return id and vim.api.nvim_buf_get_extmarks(buf, id, 0, -1, { details = true }) or {}
end

local notified = {}
local notify = vim.notify

--- Presses `key` with the cursor at `row` and `col` (0-based, bytes) while the server answers at `answering`.
--- Returns the float with the signature, or nil when the key told that there is none.
local function signature_at(row, col, answering, key)
  answers, asked, notified = answering, {}, {}
  vim.cmd "fclose!"
  vim.api.nvim_win_set_cursor(0, { row + 1, col })
  press(key or "<Leader>lh")
  wait_for("an answer to " .. (key or "<Leader>lh"), function() return #floats() > 0 or #notified > 0 end)
  return floats()[1]
end

--- Types `keys` in insert mode, which lasts until `done` returns true, two seconds have passed, or a key that
--- `done` fed has left it: the keys of `press` alone would leave insert mode at once, before a timer or a
--- server's answer.
local function insert_until(keys, done)
  local timer = assert(vim.uv.new_timer())
  local deadline = vim.uv.now() + 2000
  local function stop()
    if timer:is_closing() then return end
    timer:stop()
    timer:close()
  end
  timer:start(
    20,
    20,
    vim.schedule_wrap(function()
      if timer:is_closing() then return end
      local ran, finished = pcall(done)
      if not ran or finished or vim.uv.now() > deadline then
        stop()
        vim.api.nvim_feedkeys(vim.keycode "<Esc>", "t", false)
      end
    end)
  )
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx!", false)
  stop()
end

local run, err = xpcall(function()
  require("lazy").load { plugins = { "astrolsp" } }
  vim.notify = function(message) notified[#notified + 1] = message end

  vim.cmd "enew"
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    'greet("a", )', -- the name is columns 0 to 4, `(` is 5, the string 6 to 8, `)` is 11
    "total = 1",
    'é = greet("a", )', -- é is two bytes and one character: `(` is byte 10 and character 9
    "greet(",
    '  "a",',
    ")",
  })
  local client_id = assert(vim.lsp.start({ name = "signature-stand-in", cmd = stand_in }, { bufnr = buf }))
  wait_for("the keys of the stand-in server", function() return vim.fn.maparg("<Leader>lh", "n") ~= "" end)

  for _, lhs in ipairs { "<Leader>lh", "gK" } do
    local map = vim.fn.maparg(lhs, "n", false, true)
    ok(lhs .. " is the buffer's signature help", map.buffer == 1 and map.desc == "Signature help", vim.inspect(map))
  end

  -- a server like basedpyright: between the parentheses, but not inside the string
  local inside = { ["0:6"] = 0, ["0:9"] = 0, ["0:10"] = 1, ["0:11"] = 1 }

  local float = signature_at(0, 10, inside)
  ok("between the parentheses the float has the signature", float and float_text(float):find(SIGNATURE.label, 1, true))
  ok("and only the cursor was asked", vim.deep_equal(asked, { "0:10" }), vim.inspect(asked))
  local marks = float and marks_of(vim.api.nvim_win_get_buf(float), "user.signature_help") or {}
  ok("with the active parameter marked", #marks == 1 and marks[1][4].hl_group == "LspSignatureActiveParameter")
  ok("the float does not take the focus", vim.api.nvim_get_current_buf() == buf)

  float = signature_at(0, 2, inside)
  ok("on the name of the function the float has the signature", float ~= nil, vim.inspect(notified))
  ok("asked just inside the `(`", vim.deep_equal(asked, { "0:2", "0:6" }), vim.inspect(asked))
  marks = float and marks_of(vim.api.nvim_win_get_buf(float), "user.signature_help") or {}
  ok("with no parameter marked: the cursor is at none", #marks == 0, vim.inspect(marks))

  float = signature_at(0, 5, inside)
  ok("on the `(` the float has the signature", float ~= nil, vim.inspect(notified))
  ok("asked just inside it", vim.deep_equal(asked, { "0:5", "0:6" }), vim.inspect(asked))

  float = signature_at(0, 8, inside)
  ok("on the closing quote of a string the float has the signature", float ~= nil, vim.inspect(notified))
  ok("asked inside the `(` that is open there", vim.deep_equal(asked, { "0:8", "0:6" }), vim.inspect(asked))

  float = signature_at(0, 10, inside, "gK")
  ok("gK shows it as well", float ~= nil, vim.inspect(notified))

  -- a server like gopls: on the name, but neither inside a string nor at its first quote
  local on_name = { ["0:5"] = 0 }
  float = signature_at(0, 7, on_name)
  ok("a server that answers before the `(` alone is asked there last", float ~= nil, vim.inspect(notified))
  ok("after the cursor and the inside", vim.deep_equal(asked, { "0:7", "0:6", "0:5" }), vim.inspect(asked))

  float = signature_at(2, 6, { ["2:10"] = 0 })
  ok("a position is counted in the server's characters, not in bytes", float ~= nil, vim.inspect(asked))

  float = signature_at(4, 3, { ["3:6"] = 0 })
  ok("the `(` of a call is found on a line above", float ~= nil, vim.inspect(asked))

  float = signature_at(1, 3, inside)
  ok("outside of a call there is no float", float == nil)
  ok("only the cursor was asked there", vim.deep_equal(asked, { "1:3" }), vim.inspect(asked))
  ok("and the key says so", vim.deep_equal(notified, { "No signature help at the cursor" }), vim.inspect(notified))

  -- the ghost text
  answers = { ["*"] = 1 }
  local function ghost()
    local mark = marks_of(buf, "signature_ghost")[1]
    return mark and mark[4].virt_text[1][1]
  end
  for mode, lhs in pairs { n = "<Leader>uG", i = "<M-s>" } do
    local map = vim.fn.maparg(lhs, mode, false, true)
    ok(("%s is mapped in mode %s"):format(lhs, mode), map.buffer == 1, vim.inspect(map))
  end

  local shown
  vim.api.nvim_win_set_cursor(0, { 6, 0 })
  insert_until('ogreet("a", ', function()
    shown = ghost()
    return shown ~= nil
  end)
  ok("the ghost text is off until it is switched on", shown == nil, shown)
  local function inlay_hints() return vim.lsp.inlay_hint.is_enabled { bufnr = buf } end
  ok("and so are the inlay hints", not inlay_hints())
  vim.cmd "silent undo"

  notified = {}
  press "<Leader>uG"
  ok(
    "<Leader>uG says that both are on",
    vim.deep_equal(notified, { "Signature ghost text and inlay hints enabled" }),
    vim.inspect(notified)
  )
  ok("the inlay hints are on", inlay_hints())

  local accepted = false
  vim.api.nvim_win_set_cursor(0, { 6, 0 })
  insert_until('ogreet("a", ', function()
    shown = shown or ghost()
    if shown and not accepted then
      vim.api.nvim_feedkeys(vim.keycode "<M-s>", "m", false)
      accepted = true
    end
    return false -- LuaSnip leaves insert mode itself, to select the first placeholder
  end)
  ok("the ghost text is the parameters still missing", shown == "loud=False, times=1", shown)
  local line = vim.api.nvim_buf_get_lines(buf, 6, 7, false)[1]
  ok("<M-s> inserts them", line == 'greet("a", loud=False, times=1', line)
  ok("with the first default selected", vim.api.nvim_get_mode().mode == "s", vim.api.nvim_get_mode().mode)
  press "<Esc>"
  -- LuaSnip opens the folds at a placeholder with `silent! foldopen!`, which leaves its error where there is none
  ok("the snippet left no error of its own", vim.v.errmsg == "" or vim.v.errmsg == "E490: No fold found", vim.v.errmsg)
  vim.v.errmsg = ""
  ok("the ghost text goes when insert mode ends", ghost() == nil, ghost())

  notified = {}
  press "<Leader>uG"
  ok(
    "<Leader>uG again says that both are off",
    vim.deep_equal(notified, { "Signature ghost text and inlay hints disabled" }),
    vim.inspect(notified)
  )
  ok("the inlay hints are off again", not inlay_hints())

  vim.lsp.get_client_by_id(client_id):stop()
  ok("the AI completion was never loaded", package.loaded["minuet"] == nil)
  ok("nothing reported an error", vim.v.errmsg == "", vim.v.errmsg)
end, debug.traceback)

vim.notify = notify
harness.finish(run, err)
