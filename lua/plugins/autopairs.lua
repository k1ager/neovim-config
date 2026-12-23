-- AstroNvim lets nvim-autopairs map its keys in a listed buffer only, and deletes them in another one. The file tree
-- enters a file before it lists it, so the keys are mapped here when a buffer becomes listed.

---@type LazySpec
return {
  "windwp/nvim-autopairs",
  config = function(...)
    require "astronvim.plugins.configs.nvim-autopairs"(...)
    vim.api.nvim_create_autocmd("BufAdd", {
      group = vim.api.nvim_create_augroup("autopairs_listed", { clear = true }),
      desc = "Map the autopairs keys in a buffer when it becomes listed",
      callback = function(args)
        -- nvim-autopairs reads the filetype and the listing of the current buffer, whichever buffer it is given,
        -- and `:edit` lists a new file while the old one is still current. (That file gets its keys when it is
        -- entered; the file tree lists a buffer it has already entered, so that one is the current buffer here.)
        if args.buf == vim.api.nvim_get_current_buf() then require("nvim-autopairs").force_attach(args.buf) end
      end,
    })
  end,
}
