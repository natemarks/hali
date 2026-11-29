-- The lazy.nvim packspec of hali.nvim: merged into the user's `{ "natemarks/hali", ... }` spec.
-- `opts = {}` makes lazy.nvim call `require("hali").setup({})`. Telescope is optional: without it
-- the pickers use vim.ui.select. No `cmd`, `event` or `keys`: lazy-loading would hide
-- `:checkhealth hali` and the Telescope extension until the first `:Hali`.
return {
  {
    "natemarks/hali",
    opts = {},
    dependencies = { { "nvim-telescope/telescope.nvim", optional = true } },
  },
}
