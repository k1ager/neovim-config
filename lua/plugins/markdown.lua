-- <Leader>gm shows the buffer in the browser as github.com would show it, in Markdown buffers only.

---@type LazySpec
return {
  "AstroNvim/astrocore",
  opts = function(_, opts)
    opts.autocmds = opts.autocmds or {}
    opts.autocmds.markdown_mappings = {
      {
        event = "FileType",
        pattern = "markdown",
        desc = "The Markdown preview's <Leader> mapping",
        callback = function(ev)
          local function preview() require("user.markdown_preview").open(ev.buf) end
          local maps = { n = { ["<Leader>gm"] = { preview, desc = "Render markdown in browser" } } }
          require("astrocore").set_mappings(maps, { buffer = ev.buf })
        end,
      },
    }
  end,
}
