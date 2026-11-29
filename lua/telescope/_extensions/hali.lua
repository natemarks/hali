-- :Telescope hali [find]
local function find()
  require("hali").find()
end

return require("telescope").register_extension({
  exports = { find = find, hali = find },
})
