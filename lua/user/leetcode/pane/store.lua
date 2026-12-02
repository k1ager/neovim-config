-- What the views keep of LeetCode's answers, so that a view shown again asks nothing: a few items by key, the
-- oldest dropped. In memory only, until :Leet exit.
local M = {}

--- How many items one store keeps: with an article of at most 512 KiB each, a few megabytes.
M.MAX_ITEMS = 30

---@class user.leetcode.pane.Store
---@field items table<string, any>
---@field keys string[] oldest first
local Store = {}
Store.__index = Store

---@param key string
function Store:get(key) return self.items[key] end

--- Keeps `item` under `key`, in place of what was there, and drops the oldest item over MAX_ITEMS.
---@param key string
---@param item any
function Store:put(key, item)
  if self.items[key] == nil then self.keys[#self.keys + 1] = key end
  self.items[key] = item
  if #self.keys > M.MAX_ITEMS then self.items[table.remove(self.keys, 1)] = nil end
end

---@param key string
function Store:drop(key)
  self.items[key] = nil
  self.keys = vim.tbl_filter(function(kept) return kept ~= key end, self.keys)
end

function Store:clear()
  self.items, self.keys = {}, {}
end

---@return user.leetcode.pane.Store
function M.new() return setmetatable({ items = {}, keys = {} }, Store) end

return M
