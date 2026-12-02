-- The :Hali command. Nothing is required until it runs, and no keymap is defined.
if vim.g.loaded_hali then
  return
end
vim.g.loaded_hali = 1

vim.api.nvim_create_user_command("Hali", function(opts)
  require("hali").command(opts.fargs)
end, {
  nargs = "?",
  desc = "hali: find Resources, browse Concepts, Types and relations, or show the current buffer's"
    .. " Resource (find|concepts|types|related|info)",
  complete = function(arglead)
    local names = {}
    for name in pairs(require("hali").subcommands) do
      if vim.startswith(name, arglead) then
        table.insert(names, name)
      end
    end
    table.sort(names)
    return names
  end,
})
