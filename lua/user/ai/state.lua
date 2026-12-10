-- The AI chosen in <Leader>As (provider, Claude's connection, the models), kept across sessions in
-- stdpath("state")/ai_provider.json. The file is checked when it is read: a damaged one only means the defaults.
local M = {}

local claude = require "user.ai.claude"
local json_file = require "user.json_file"
local opencode = require "user.ai.opencode"
local providers = require "user.ai.providers"

local function notify(msg, level) vim.notify(msg, level or vim.log.levels.INFO, { title = "AI provider" }) end

local state_file = vim.fn.stdpath "state" .. "/ai_provider.json"
-- { provider = "opencode" | "claude" | a name in providers.list,
--   route = "login" | "api", model = a name in claude.models   (Claude's connection and model, chosen last),
--   models = { [provider] = model id }                         (the other providers' models, chosen last),
--   opencode = { name, provider, context } }
-- OpenCode's model is models.opencode, as "provider/model", and has no default. `opencode` is what OpenCode
-- said about it when it was chosen: its name, its provider's name and its context in tokens.
local state

--- What the file says about OpenCode's model, as far as it can be that.
local function opencode_model(saved)
  if type(saved) ~= "table" then return {} end
  return {
    name = type(saved.name) == "string" and saved.name or nil,
    provider = type(saved.provider) == "string" and saved.provider or nil,
    context = type(saved.context) == "number" and saved.context > 0 and saved.context or nil,
  }
end

--- The choice, read from the file the first time. Change it with `save`.
function M.load()
  if state then return state end
  state = { provider = "opencode", route = "login", model = "opus", models = {}, opencode = {} }
  local saved = json_file.read(state_file)
  if saved.provider == "claude" or providers.list[saved.provider] then state.provider = saved.provider end
  if saved.route == "api" then state.route = "api" end
  if claude.models[saved.model] then state.model = saved.model end
  local models = type(saved.models) == "table" and saved.models or {}
  for id, model in pairs(models) do
    if providers.list[id] and providers.valid_model_id(model) then state.models[id] = model end
  end
  if opencode.valid_model(models.opencode) then
    state.models.opencode, state.opencode = models.opencode, opencode_model(saved.opencode)
  end
  return state
end

--- Store `changes` (keys of the state; `models` is merged provider by provider). The file is read again first:
--- what another Neovim chose meanwhile for the other keys stays, and so do keys this version does not know.
function M.save(changes)
  local s, file = M.load(), json_file.read(state_file)
  for key, value in pairs(changes) do
    if key == "models" then
      local models = {}
      for id, model in pairs(type(file.models) == "table" and file.models or {}) do
        if type(id) == "string" then models[id] = model end
      end
      for id, model in pairs(value) do
        models[id], s.models[id] = model, model
      end
      file.models = models
    else
      file[key], s[key] = value, value
    end
  end
  -- (an empty table would be written as a list)
  if type(file.models) ~= "table" or next(file.models) == nil then file.models = nil end
  if not json_file.write(state_file, file) then
    notify("Could not write " .. state_file .. ": the choice holds until Neovim closes", vim.log.levels.WARN)
  end
end

--- the model id in use with `provider` ("opencode" or a name in providers.list): the one chosen last, or its
--- default. OpenCode has none: nil until a model is chosen.
function M.model_id(provider)
  local chosen = M.load().models[provider]
  if chosen or provider == "opencode" then return chosen end
  return providers.list[provider].default
end

--- OpenCode's model as its row in <Leader>As names it ("Qwen3 4B · Ollama"), or nil when none is chosen.
function M.opencode_model()
  local s = M.load()
  local id = s.models.opencode
  if not id then return nil end
  return ("%s · %s"):format(s.opencode.name or id:match "/(.+)$", s.opencode.provider or id:match "^[^/]+")
end

--- the model in use, for messages: "Claude Opus 5.5", "GPT-6.2 Sol (OpenAI)", "Qwen3 4B · Ollama (OpenCode)"
function M.label()
  local s = M.load()
  if s.provider == "opencode" then
    local model = M.opencode_model()
    return model and (model .. " (OpenCode)") or "OpenCode (no model chosen)"
  end
  if s.provider == "claude" then return claude.models[s.model].name end
  return ("%s (%s)"):format(providers.model_name(s.provider, M.model_id(s.provider)), providers.list[s.provider].name)
end

-- Below this many tokens of context a model gets the AI actions' small limits, which were measured with 8k.
-- The large ones fit a context of 128k, but for a review of more than some 350000 characters: the model's
-- provider refuses that one.
local small_below = 128000

--- Does OpenCode's model have a small context? Only what OpenCode said counts: one it gave no size for does not.
function M.opencode_is_small()
  local context = M.load().opencode.context
  return context ~= nil and context < small_below
end

--- Is the model in use one with a small context? The AI actions then send it less and ask for less.
function M.small_context() return M.load().provider == "opencode" and M.opencode_is_small() end

--- the API id of the Claude model chosen last, for the CodeCompanion chat with the API key
function M.claude_model_id() return claude.models[M.load().model].id end

--- its short name ("fable", "opus", ...), which is what Claude Code calls it: for the chat through the login
function M.claude_model() return M.load().model end

return M
