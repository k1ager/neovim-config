-- Ollama, as far as ghost-text completion uses it (lua/plugins/minuet.lua): where it is, and unloading a
-- model. The AI actions and the chat reach local models through OpenCode (lua/user/ai/opencode.lua).
local M = {}

M.url = "http://localhost:11434"

--- Unload `model`, which gives its memory back at once. Does not wait for it.
function M.unload(model)
  local body = vim.json.encode { model = model, keep_alive = 0 }
  vim.system({ "curl", "-s", "--max-time", "2", M.url .. "/api/generate", "-d", body }, { text = true })
end

return M
