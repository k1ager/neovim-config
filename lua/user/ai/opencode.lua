-- OpenCode (https://opencode.ai) as the AI: every model it lists (its own, those of the providers connected in
-- it, those of a local runner such as Ollama or Magnitude that its configuration names). Nothing here talks
-- to a model's provider itself.
--   M.models     what it lists, for <Leader>As
--   M.chat       one request of an AI action: OpenCode's stateless generation (which it calls experimental),
--                which sends the model the prompt and nothing else (no agent, no tools). It takes one prompt
--                and answers whole, so a request's system text leads the prompt, its length limit is not
--                passed on and nothing streams.
--   M.chat_env   what the `opencode acp` of a CodeCompanion chat is started with: the model and the agent
-- The requests go to OpenCode's background service over HTTP: its CLI takes a request only as an argument,
-- where the process list shows it. The CLI says where the service is and what its password is.
local M = {}

local stream = require "user.ai.stream"

local api = {
  name = "OpenCode",
  auth = "Authorization: Basic %s",
  error_message = function(data)
    local message = type(data) == "table" and data.message
    return type(message) == "string" and message ~= "" and message or nil
  end,
}

local service -- { url, auth } of the background service, once asked for

--- Where the background service is, and what its Authorization header carries. Starts the service when it is
--- not running (`opencode service start` answers with the address either way). Raises when there is none.
local function connect()
  if service then return service end
  if vim.fn.executable "opencode" ~= 1 then error("OpenCode (the `opencode` command) is not installed", 0) end
  local function said(...)
    local res = vim.system({ "opencode", "service", ... }, { text = true }):wait(10000)
    return res.code == 0 and vim.trim(res.stdout or "") or ""
  end
  local url, password = said("start"):match "^https?://%S+$", said("get", "password")
  if not url or password == "" then
    error("OpenCode's background service does not start (`opencode service start`)", 0)
  end
  service = { url = url, auth = vim.base64.encode("opencode:" .. password) }
  return service
end

--- `path` of the service's API, asked for with GET: `on_data(data)` with the `data` of its answer, or
--- `on_data(nil, why)`. On the main loop, after this returns.
local function get(path, on_data)
  local connected, found = pcall(connect)
  if not connected then
    return vim.schedule(function() on_data(nil, tostring(found)) end)
  end
  stream.get(api, found.url .. path, found.auth, 20, function(body, why)
    if not body then
      service = nil -- (asked for anew next time: the service may have moved)
      return on_data(nil, why)
    end
    local data = (stream.decode(body) or {}).data
    if type(data) ~= "table" then return on_data(nil, "OpenCode's answer to " .. path .. " is not a list") end
    on_data(data)
  end)
end

--- Can `id` be a model of OpenCode's ("provider/model")? It is stored in the state file and sent as JSON.
function M.valid_model(id) return type(id) == "string" and #id <= 300 and id:match "^[^/%c]+/[^%c]+$" ~= nil end

-- The service reads its providers when it is first asked about them, and answers meanwhile: a list of models
-- with none, then with a part of them, and a generation with "model not found". Nothing says when it is done
-- (about a second after the first question, measured), so both are asked again, this far apart:
local loading_ms = 400

--- What the service says its chat models are, once that can be relied on: `on_models(models)`, or
--- `on_models(nil, why)`. A list with models in it counts at once; after an empty one, when it comes the same
--- twice.
local function settled_models(on_models)
  local function ask(before, tries)
    get("/api/model", function(models, why)
      if not models then return on_models(nil, why) end
      local settled = #models > 0 and (before == nil or #models == before)
      if settled or tries == 0 then return on_models(models) end
      vim.defer_fn(function() ask(#models, tries - 1) end, loading_ms)
    end)
  end
  ask(nil, 15)
end

--- OpenCode's chat models in its order: `on_models(list)` of { id = "provider/model", name, provider (the
--- provider's name), context (tokens, when OpenCode knows it) }, or `on_models(nil, why)`. On the main loop.
function M.models(on_models)
  local function listed(models, providers)
    local names, list = {}, {}
    for _, provider in ipairs(providers) do
      if type(provider.id) == "string" and type(provider.name) == "string" then names[provider.id] = provider.name end
    end
    for _, model in ipairs(models) do
      local id = type(model.id) == "string"
        and type(model.providerID) == "string"
        and model.providerID .. "/" .. model.id
      if id and M.valid_model(id) and model.enabled ~= false then
        list[#list + 1] = {
          id = id,
          name = type(model.name) == "string" and model.name or model.id,
          provider = names[model.providerID] or model.providerID,
          context = tonumber(vim.tbl_get(model, "limit", "context")),
        }
      end
    end
    on_models(list)
  end
  settled_models(function(models, no_models)
    if not models then return on_models(nil, no_models) end
    get("/api/provider", function(providers, no_names)
      if not providers then return on_models(nil, no_names) end
      listed(models, providers)
    end)
  end)
end

--- Does OpenCode list `model`? true, or false and why not. Waits for the answer: for a caller that cannot go
--- on without it.
function M.has_model(model)
  local answered, list, why = false, nil, nil
  M.models(function(models, reason)
    answered, list, why = true, models, reason
  end)
  vim.wait(30000, function() return answered end, 20)
  if not answered then return false, "OpenCode did not say which models it has" end
  if not list then return false, why end
  for _, entry in ipairs(list) do
    if entry.id == model then return true end
  end
  return false, ("OpenCode no longer lists %s (<Leader>As)"):format(model)
end

--- `request`: { system, messages = { { role, content }, ... } }; `model`: an id of `M.models`. The answer
--- comes whole: `on_done(text, info)` as with `run` in stream.lua, and no `on_text` before it. The handle's
--- `cancel()` drops the request. Raises when OpenCode cannot be asked.
function M.chat(request, model, _, on_done)
  local found = connect()
  local provider, id = model:match "^([^/]+)/(.+)$"
  local body = {
    prompt = request.system .. "\n\n" .. stream.transcript(request.messages),
    model = { providerID = provider, id = id },
  }
  local cancelled, sent = false, nil
  local function send(tries)
    local unknown_model = false
    local this = vim.tbl_extend("force", api, {
      error_message = function(data)
        unknown_model = type(data) == "table" and data._tag == "ModelNotFoundError"
        return api.error_message(data)
      end,
    })
    -- (a local model can take minutes for a long answer)
    sent = stream.call(
      this,
      found.url .. "/api/experimental/generate/text",
      found.auth,
      body,
      900,
      function(answer, why)
        if cancelled then return end
        if not answer and unknown_model and tries > 0 then
          return vim.defer_fn(function()
            if cancelled then return end
            local started, failure = pcall(send, tries - 1)
            if not started then on_done("", { error = tostring(failure) }) end
          end, loading_ms)
        end
        if not answer then
          if not unknown_model then service = nil end -- (asked for anew next time: the service may have moved)
          return on_done("", { error = why })
        end
        local text = vim.tbl_get(stream.decode(answer) or {}, "data", "text")
        if type(text) ~= "string" then return on_done("", { error = "OpenCode's answer has no text" }) end
        on_done(text, {})
      end
    )
  end
  send(5)
  return {
    cancel = function()
      cancelled = true
      sent.cancel()
    end,
  }
end

-- The agents a chat can have (<Leader>AS, "OpenCode chat"):
--   lean  no tools and a prompt of a few lines, which a small model has room for. It is defined here and not in
--         OpenCode's configuration, so the chat has it whatever that holds. Without the title OpenCode asks the
--         model for next to the first answer: a local model writes one answer at a time.
--   full  OpenCode's own agent: its tools under OpenCode's permissions, and its prompt of some thousand tokens
local lean = {
  default_agent = "editor",
  agents = {
    editor = {
      description = "Chat in the editor, without tools",
      mode = "primary",
      system = "You answer a programmer's questions in a chat inside their text editor. You have no tools: "
        .. "you see what the chat sends you and nothing else. Answer briefly, with code where it says more.",
      permissions = { { action = "*", resource = "*", effect = "deny" } },
    },
    title = { disabled = true },
  },
}

--- The environment `opencode acp` is started with for a chat with `model` (an id of `M.models`) and `agent`
--- ("lean" or "full"). A project's own OpenCode configuration is left out either way: what a repository brings
--- along (agents, permissions, plugins) is not for a chat that was not asked about it. The lean agent gets
--- neither ~/.claude/CLAUDE.md nor Claude Code's skills, which OpenCode would add to its prompt.
function M.chat_env(model, agent)
  local config = { model = model }
  local env = { OPENCODE_DISABLE_PROJECT_CONFIG = "1" }
  if agent ~= "full" then
    config = vim.tbl_extend("error", config, lean)
    env.OPENCODE_DISABLE_CLAUDE_CODE = "1"
  end
  env.OPENCODE_CONFIG_CONTENT = vim.json.encode(config)
  return env
end

return M
