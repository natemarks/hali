-- :Telescope hali [find|concepts|types|related]
local function find()
  require("hali").find()
end

return require("telescope").register_extension({
  exports = {
    find = find,
    concepts = function()
      require("hali").concepts()
    end,
    types = function()
      require("hali").types()
    end,
    related = function()
      require("hali").related()
    end,
    hali = find,
  },
})
