-- `setup` is the whole configuration (spec §10.4). Every call starts from the defaults.
local M = {}

local defaults = { cmd = "hali", max_results = 5000 }
local current = vim.deepcopy(defaults)

--- Merge `opts` onto the defaults. Invalid values raise; unknown keys warn and are ignored.
function M.setup(opts)
  opts = opts or {}
  vim.validate("opts", opts, "table")
  local merged = vim.deepcopy(defaults)
  for key, value in pairs(opts) do
    if defaults[key] == nil then
      vim.notify("hali: unknown option `" .. tostring(key) .. "` ignored", vim.log.levels.WARN)
    else
      merged[key] = value
    end
  end
  vim.validate("cmd", merged.cmd, { "string", "table" })
  if type(merged.cmd) == "table" then
    vim.validate("cmd", #merged.cmd, function(n)
      return n > 0
    end, "a non-empty list")
    for _, part in ipairs(merged.cmd) do
      vim.validate("cmd item", part, "string")
    end
  end
  vim.validate("max_results", merged.max_results, "number")
  vim.validate("max_results", merged.max_results, function(n)
    return n >= 1 and n == math.floor(n)
  end, "a positive integer")
  current = merged
end

function M.get()
  return current
end

return M
