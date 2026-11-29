-- :Telescope hali [find|concepts|types|related], through `:Hali`'s own entry point.
local function run(subcommand)
  return function()
    require("hali").command({ subcommand })
  end
end

return require("telescope").register_extension({
  exports = {
    find = run("find"),
    concepts = run("concepts"),
    types = run("types"),
    related = run("related"),
    hali = run("find"),
  },
})
