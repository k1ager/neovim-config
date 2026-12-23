-- CodeCompanion: the chat of <Leader>AC (`open_chat` in lua/user/ai/chat.lua), its adapters, tools and rules.
-- The chat's tools are sandboxed by lua/user/ai/sandbox/; when that cannot be put in place the chat starts
-- without tools (`locked_down` below). Claude Code and OpenCode run tools of their own, under their own rules.

-- The server-side tools of CodeCompanion's adapters, switched off in the options below and in `locked_down()`.
-- They run at the provider, past the sandbox and without asking, and the web ones would replace the chat's own,
-- which ask first. tests/ai_sandbox.lua fails when an adapter has tools and no entry.
local server_tools = {
  anthropic = { "code_execution", "memory", "web_fetch", "web_search" },
  gemini = { "web_search" },
  openai = { "web_search" },
  openrouter = { "fetch_webpage", "web_search" },
}

-- curl follows redirects for CodeCompanion's requests, and takes the key along to another host when it is in
-- a header of the provider's own (x-api-key, x-goog-api-key). An API does not redirect: no redirects.
local no_redirects = { "--max-redirs", "0" }

-- only the adapters below: CodeCompanion's presets would be offered in a chat, and some put a key among
-- curl's arguments (gemini_legacy in its address, mistral and copilot when they list models)
local only_configured = { show_presets = false }

--- `available_tools` for the adapter `name`: every one of its server-side tools switched off.
local function no_server_tools(name)
  local tools = {}
  for _, tool in ipairs(server_tools[name] or {}) do
    tools[tool] = { enabled = false }
  end
  -- (and whatever else this version of CodeCompanion gives it)
  pcall(function()
    for tool in pairs(require("codecompanion.adapters.http." .. name).available_tools or {}) do
      tools[tool] = { enabled = false }
    end
  end)
  return tools
end

-- An agent that reads and writes files itself, under its own rules, is not offered the editor's file access:
-- its requests would bypass those rules, unchecked.
local own_files = { clientCapabilities = { fs = { readTextFile = false, writeTextFile = false } } }

-- For the Claude Code chat, whatever else is set: Claude Code reads ~/.claude/CLAUDE.md and the project's
-- CLAUDE.md files by itself, which is not for the editor's chat (see `rules` below). It does not get the other
-- providers' API keys either: for the process it runs in they are empty. (An empty value has to come from a
-- function: CodeCompanion looks a string up.)
local function empty() return "" end
local claude_code = {
  env = {
    CLAUDE_CODE_DISABLE_CLAUDE_MDS = "1",
    OPENAI_API_KEY = empty,
    GEMINI_API_KEY = empty,
    GOOGLE_API_KEY = empty,
    OPENROUTER_API_KEY = empty,
  },
  parameters = own_files,
}

--- OpenCode's chat (`opencode acp`), started with what <Leader>As and <Leader>AS say at that moment: the model,
--- and the agent `agent()` names. Without a model that OpenCode lists no chat starts: OpenCode would answer with
--- another one, and not say so. The API keys in the environment stay: OpenCode's providers can be connected
--- with them.
local function opencode_adapter(agent)
  local function start(self)
    local opencode = require "user.ai.opencode"
    local model = require("user.ai").model_id "opencode"
    if not model then error("no model of OpenCode's is chosen (<Leader>As)", 0) end
    local listed, why = opencode.has_model(model)
    if not listed then error(why, 0) end
    self.env_replaced = vim.tbl_extend("force", self.env_replaced or {}, opencode.chat_env(model, agent()))
  end
  return function()
    return require("codecompanion.adapters").extend("opencode", {
      parameters = own_files,
      handlers = {
        lifecycle = {
          setup = function(self)
            local started, why = pcall(start, self)
            if not started then
              vim.notify("No OpenCode chat: " .. tostring(why), vim.log.levels.ERROR, { title = "AI provider" })
            end
            return started
          end,
        },
      },
    })
  end
end

-- What the chat is left with when its sandbox cannot be put in place: no tools, no rules files, OpenCode with
-- its agent without tools, and <Leader>As leaves it there (`vim.g.ai_chat_locked`). Spelled out here, with
-- nothing from lua/user/ that is not asked for under pcall or only when it is used, so that it holds whatever
-- else is broken: a chat that cannot be given that agent does not start.
local function locked_down()
  local tools = {}
  for _, name in ipairs {
    "ask_questions",
    "create_file",
    "delete_file",
    "edit_file",
    "fetch_webpage",
    "file_search",
    "get_changed_files",
    "get_diagnostics",
    "grep_search",
    "memory",
    "overwrite_file",
    "read_file",
    "run_command",
    "search_help",
    "web_search",
  } do
    tools[name] = { enabled = false }
  end
  -- (and whatever else this version of CodeCompanion has)
  pcall(function()
    for name in pairs(require("codecompanion.config").interactions.chat.tools) do
      if name ~= "opts" and name ~= "groups" then tools[name] = { enabled = false } end
    end
  end)
  -- their server-side tools are not the chat's tools: switching those off does not reach them. (The chat
  -- starts with OpenCode, but its adapter can be changed from inside a chat.)
  local adapters = {}
  for name in pairs(server_tools) do
    adapters[name] = function()
      return require("codecompanion.adapters").extend(
        name,
        { available_tools = no_server_tools(name), raw = no_redirects }
      )
    end
  end
  -- (CodeCompanion's own request for Anthropic's models is not to be made, `chat_models` in
  -- lua/user/ai/claude.lua says why: here it gets a list without asking)
  adapters.anthropic = function()
    local model = { context_window = 1000000, max_tokens = 64000 }
    local known =
      { ["claude-opus-5-5"] = { formatted_name = "Claude Opus 5.5", meta = model, opts = { can_reason = true } } }
    pcall(function() known = require("user.ai.claude").chat_models(nil) end)
    return require("codecompanion.adapters").extend("anthropic", {
      available_tools = no_server_tools "anthropic",
      raw = no_redirects,
      schema = { model = { default = "claude-opus-5-5", choices = function() return known end } },
    })
  end
  adapters.opts = only_configured
  return {
    interactions = {
      chat = { adapter = "opencode", tools = tools },
      inline = { adapter = "opencode" },
      -- (CodeCompanion's default for both is its Copilot preset)
      cmd = { adapter = "opencode" },
      background = { adapter = "opencode" },
      code_review = { enabled = false },
    },
    adapters = {
      http = adapters,
      acp = {
        opts = only_configured,
        claude_code = function() return require("codecompanion.adapters").extend("claude_code", claude_code) end,
        opencode = opencode_adapter(function() return "lean" end),
      },
    },
    rules = { opts = { chat = { enabled = false, autoload = {} }, inline = { autoload = {} }, show_presets = false } },
  }
end

--- Put the sandbox in place: true, or false and the reason.
local function install_sandbox()
  local loaded, sandbox = pcall(require, "user.ai.sandbox")
  if not loaded then return false, "lua/user/ai/sandbox/ does not load: " .. tostring(sandbox) end
  local called, ok, why = pcall(sandbox.install)
  if not called then return false, tostring(ok) end
  return ok, why
end

---@type LazySpec
return {
  "olimorris/codecompanion.nvim",
  -- community.lua turns the plugin off: it is on only when this file, which sandboxes it, could be loaded
  enabled = true,
  -- the community module loads it on every opened file (~13ms); its commands, the <Leader>A mappings and
  -- require() already load it on demand
  event = function() return {} end,
  init = function()
    vim.api.nvim_create_autocmd("User", {
      pattern = "CodeCompanionRequestFinished",
      group = vim.api.nvim_create_augroup("ai_request_headers", { clear = true }),
      desc = "Remove the files with a request's headers (the API key) that CodeCompanion leaves behind",
      callback = function()
        -- (a little later: a file that is some seconds old has been read by the curl it was written for)
        vim.defer_fn(function()
          pcall(function() require("user.ai.sandbox").remove_request_headers(10) end)
        end, 15000)
      end,
    })
    vim.api.nvim_create_autocmd("User", {
      pattern = "CodeCompanionChatCreated",
      group = vim.api.nvim_create_augroup("ai_sandbox", { clear = true }),
      desc = "Make sure the chat's tools are still sandboxed (a plugin reload loads CodeCompanion's modules anew)",
      callback = function(args)
        if install_sandbox() then return end
        -- the options were set with the sandbox in place and it is gone: take the tools away where they are,
        -- from this chat too
        local tools = require("codecompanion.config").interactions.chat.tools
        for name, tool in pairs(locked_down().interactions.chat.tools) do
          if type(tools[name]) == "table" then tools[name].enabled = tool.enabled end
        end
        pcall(function()
          local chat = require("codecompanion").buf_get_chat(args.data.bufnr)
          chat.tools:refresh { adapter = chat.adapter }
        end)
      end,
    })
  end,
  specs = {
    {
      "AstroNvim/astrocore",
      opts = function(_, opts)
        local maps = opts.mappings
        maps.x = maps.x or {}
        -- visual-only (x): `v` mappings also apply in select mode, where typing a space into a snippet
        -- placeholder would start a <Leader> mapping
        for lhs, map in pairs(maps.v or {}) do
          if lhs:match "^<Leader>A" then
            maps.x[lhs], maps.v[lhs] = map, nil
          end
        end
        -- <Leader>Ac writes the commit message (lua/user/ai/commit.lua): it takes the place of the community
        -- module's chat toggle, which moves to <Leader>AC as the chat of the AI chosen.
        local chat = { function() require("user.ai").open_chat() end, desc = "AI chat (Claude Code, or CodeCompanion)" }
        maps.n["<Leader>AC"], maps.x["<Leader>AC"] = chat, chat
        maps.x["<Leader>Ac"] = nil
        maps.n["<Leader>Ac"] =
          { function() require("user.ai.commit").open() end, desc = "Write commit message (commit buffer)" }
        -- <Leader>Ai (lua/user/ai/inline.lua) takes the place of CodeCompanion's inline assistant (visual
        -- <Leader>Aq; the normal-mode key is lua/plugins/minuet.lua's), which does not show the answer while it
        -- is written.
        local inline = function() require("user.ai.inline").run() end
        maps.n["<Leader>Ai"] = { inline, desc = "Inline prompt (write at cursor)" }
        maps.x["<Leader>Ai"] = { inline, desc = "Inline prompt (rewrite selection)" }
        maps.x["<Leader>Aq"] = nil
        -- no action palette: every entry in it that is used here has its own key
        maps.n["<Leader>Ap"], maps.x["<Leader>Ap"] = nil, nil
        maps.n["<Leader>As"] = { function() require("user.ai").select() end, desc = "AI provider and model" }
        maps.n["<Leader>AS"] =
          { function() require("user.ai.settings").open() end, desc = "AI settings (rules, tags, tool sandbox)" }
        local review = function() require("user.ai.review").run() end
        maps.n["<Leader>AR"] = { review, desc = "Review and fix inline (buffer)" }
        maps.x["<Leader>AR"] = { review, desc = "Review and fix inline (selection)" }
      end,
    },
  },
  opts = function(_, opts)
    -- first: nothing below may leave the chat's tools without it
    local sandboxed, why = install_sandbox()
    local configured, result = pcall(function()
      if not sandboxed then error(why, 0) end
      local sandbox = require "user.ai.sandbox"
      local ai = require "user.ai"
      --- The chat adapter of a provider in lua/user/ai/providers.lua: its key (never an argument of a
      --- command: CodeCompanion hands it to curl in a file), the model chosen in <Leader>As, no server-side
      --- tools.
      local function provider_adapter(id)
        local provider = require("user.ai.providers").list[id]
        return function()
          return require("codecompanion.adapters").extend(provider.chat, {
            env = { api_key = function() return (ai.key(id)) end },
            schema = { model = { default = ai.model_id(id) } },
            available_tools = no_server_tools(provider.chat),
            raw = no_redirects,
          })
        end
      end
      -- the web tools can send anything the model has read to any address; by default they run without asking
      local ask_first = { opts = { require_approval_before = true, protect = true } } -- protect: auto mode asks too
      local off = function() return { enabled = false } end
      return require("astrocore").extend_tbl(opts, {
        interactions = {
          -- the chat follows the provider chosen with <Leader>As (`apply_to_chat` in lua/user/ai/chat.lua changes it for new chats)
          chat = {
            adapter = (ai.chat_adapter()),
            tools = {
              fetch_webpage = ask_first,
              web_search = vim.deepcopy(ask_first),
              -- runs git outside the sandbox, and git runs what a repository's configuration names (a model
              -- can still ask to run `git diff` as a command, which is sandboxed)
              get_changed_files = off(),
              -- what it stores is obeyed by later chats, and it reads and writes files unchecked
              memory = off(),
              -- in a chat set to "auto", commands that begin with one of these run without asking: by default
              -- also `ls` and `git status`, with any arguments the model adds
              run_command = { opts = { safe_commands = { "pwd" } } },
            },
          },
          -- (`:CodeCompanion`, which no key runs: <Leader>Ai is lua/user/ai/inline.lua)
          inline = { adapter = "opencode" },
          -- A preset is resolved by its module whatever `show_presets` says, and these two default to the Copilot
          -- preset, whose tokens go among curl's arguments (`:CodeCompanionCmd` is the first; the second runs for
          -- chat callbacks and the tool judge). An ACP adapter does nothing there.
          cmd = { adapter = (ai.chat_adapter()) },
          background = { adapter = (ai.chat_adapter()) },
          -- it runs `git add --all` and more outside the sandbox each time a chat is submitted, in whatever
          -- repository Neovim is in (<Leader>AR is this configuration's own review: lua/user/ai/review.lua)
          code_review = { enabled = false },
        },
        adapters = {
          http = {
            opts = only_configured,
            anthropic = function()
              local claude = require "user.ai.claude"
              -- What the models can do, asked from the API in place of CodeCompanion (`chat_models` in
              -- lua/user/ai/claude.lua says why). Asked here, before a chat takes its settings from the answer;
              -- CodeCompanion asks `choices` several times per chat, which never waits for the keyring.
              claude.chat_models(ai.api_key(), { async = false })
              return require("codecompanion.adapters").extend("anthropic", {
                env = { api_key = function() return ai.api_key() end },
                schema = {
                  model = {
                    default = ai.claude_model_id(),
                    choices = function(_, request) return claude.chat_models(ai.known_key "claude", request) end,
                  },
                },
                -- (its memory tool is the one switched off above)
                available_tools = no_server_tools "anthropic",
                raw = no_redirects,
              })
            end,
            openai = provider_adapter "openai",
            gemini = provider_adapter "gemini",
            openrouter = provider_adapter "openrouter",
          },
          acp = {
            opts = only_configured,
            opencode = opencode_adapter(function() return require("user.ai.settings").get "opencode_agent" end),
            -- Claude through the Claude Code login
            claude_code = function()
              local path = ai.bridge_path() or "claude-agent-acp"
              return require("codecompanion.adapters").extend(
                "claude_code",
                vim.tbl_extend("error", claude_code, {
                  commands = { default = { path }, yolo = { path, "--yolo" } },
                  -- the model chosen in <Leader>As, by the name Claude Code lists it under ("fable", "opus",
                  -- ...), asked for when a chat's session starts. One this login does not offer is not asked
                  -- for: the chat runs Claude Code's default model, and only CodeCompanion's log says so.
                  defaults = { session_config_options = { model = function() return ai.claude_model() end } },
                })
              )
            end,
          },
        },
        -- Instructions that go along with every chat. CodeCompanion's own groups (~/.claude/CLAUDE.md, the
        -- project's CLAUDE.md/AGENTS.md/.cursorrules/...) are not attached and /rules does not offer them: they
        -- fill a context of 8k before the conversation starts and can pull in any file they name. A chat gets the
        -- group of the model it talks to (`rules_group` in lua/user/ai/chat.lua, asked for each new chat), and
        -- .nvim-ai.md only once you have approved what it says: a repository can bring one along.
        rules = {
          editor_local = {
            description = "Short instructions for a model with a small context (ai-rules-local.md, .nvim-ai.md)",
            files = { ai.rules_files.editor_local, sandbox.project_rules },
          },
          editor_cloud = {
            description = "Instructions for a model with a large context (ai-rules-cloud.md, .nvim-ai.md)",
            files = { ai.rules_files.editor_cloud, sandbox.project_rules },
          },
          opts = {
            -- (nothing when the sandbox cannot check the files it is about to send)
            chat = { autoload = function() return sandbox.rules_locked() and {} or ai.rules_group() end },
            -- (a group here goes to an HTTP adapter only, and the inline one is OpenCode's)
            inline = { autoload = {} },
            show_presets = false,
          },
        },
        -- Skills (`/skills`) from your own directories only. CodeCompanion also offers those a project brings
        -- (.claude/skills, .codecompanion/skills), ahead of yours of the same name: picking one gives the chat
        -- tools and the project's instructions, which is what .nvim-ai.md needs your approval for.
        skills = { dirs = { "~/.config/codecompanion/skills", "~/.agents/skills", "~/.claude/skills" } },
        opts = {
          log_level = "ERROR", -- DEBUG logs every request in full
        },
      })
    end)
    vim.g.ai_chat_locked = not configured or nil
    if configured then return result end
    vim.schedule(
      function()
        vim.notify(
          "The AI chat is on OpenCode, without tools and rules files: its sandbox is not in place.\n"
            .. tostring(result),
          vim.log.levels.ERROR,
          { title = "AI sandbox" }
        )
      end
    )
    return vim.tbl_deep_extend("force", opts or {}, locked_down())
  end,
}
