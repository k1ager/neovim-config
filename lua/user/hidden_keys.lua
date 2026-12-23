-- Takes global mappings, and other features' mappings of a buffer, out of single buffers where they have no use,
-- and puts them back when the buffer is to be ordinary again. A key is taken out by a no-op mapped over it, local
-- to the buffer, which which-key leaves out of its popup.
local M = {}

-- What every shadow maps to: it tells a shadow from anyone else's mapping, whatever its description.
local function noop() end

---@class user.hidden_keys.Shadowed
---@field mode string
---@field lhs string
---@field own table? the buffer's own mapping that the shadow replaced (a `maparg()` dictionary), nil for a global one

-- The mapping of `lhs` in `mode` that is local to `buf`, as a `maparg()` dictionary, or nil.
local function own_mapping(buf, mode, lhs)
  local map = vim.api.nvim_buf_call(buf, function() return vim.fn.maparg(lhs, mode, false, true) end)
  return map.buffer == 1 and map or nil
end

local function shadow(buf, mode, lhs) vim.keymap.set(mode, lhs, noop, { buffer = buf, desc = "which_key_ignore" }) end

--- Shadows the global normal and visual mode mappings that `hides` accepts. A key the buffer maps itself is left
--- alone, so calling this again only picks up new global mappings.
---@param buf integer
---@param hides fun(lhs: string): boolean
---@return user.hidden_keys.Shadowed[] shadowed what it shadowed now
function M.hide(buf, hides)
  local shadowed = {}
  for _, mode in ipairs { "n", "x" } do
    local own = {}
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      own[map.lhs] = true
    end
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      if not own[map.lhs] and hides(map.lhs) then
        shadow(buf, mode, map.lhs)
        shadowed[#shadowed + 1] = { mode = mode, lhs = map.lhs }
      end
    end
  end
  return shadowed
end

--- Shadows the normal and visual mode mappings local to `buf` that `hides` accepts: other features' keys of that
--- buffer (mappings made for its filetype, for instance). Shadows already there are left alone, so calling this
--- again only picks up new mappings, and a mapping someone put back over a shadow.
---@param buf integer
---@param hides fun(lhs: string): boolean
---@return user.hidden_keys.Shadowed[] shadowed what it shadowed now, with the mappings it replaced
function M.hide_own(buf, hides)
  local shadowed = {}
  for _, mode in ipairs { "n", "x" } do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      if map.callback ~= noop and hides(map.lhs) then
        local own = own_mapping(buf, mode, map.lhs)
        shadow(buf, mode, map.lhs)
        shadowed[#shadowed + 1] = { mode = mode, lhs = map.lhs, own = own }
      end
    end
  end
  return shadowed
end

--- Takes away the shadows `shadowed` names that are still in `buf`, and puts back the buffer's own mappings they
--- replaced. `shadowed` may name a key more than once, when something put its mapping back over the shadow and it
--- was shadowed again: the latest mapping is the one put back. A key whose shadow was replaced since is left as it
--- is now.
---@param buf integer
---@param shadowed user.hidden_keys.Shadowed[]
function M.restore(buf, shadowed)
  local keys, latest = {}, {}
  for _, entry in ipairs(shadowed) do
    local key = entry.mode .. " " .. entry.lhs
    if latest[key] == nil then keys[#keys + 1] = entry end
    latest[key] = entry.own or latest[key] or false
  end
  for _, entry in ipairs(keys) do
    local now = own_mapping(buf, entry.mode, entry.lhs)
    if now and now.callback == noop then
      vim.keymap.del(entry.mode, entry.lhs, { buffer = buf })
      local own = latest[entry.mode .. " " .. entry.lhs]
      if own then vim.api.nvim_buf_call(buf, function() vim.fn.mapset(own) end) end
    end
  end
end

return M
