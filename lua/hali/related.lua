-- `:Hali related`: the Resources related to the current buffer's Resource, in both directions,
-- from the `relations` of `hali show` (spec §10.1). One entry per relation, in the CLI's order.
local info = require("hali.info")
local text = require("hali.text")

local M = {}

local TITLE_CHARS = 60

--- Open the picker over the relations of the current buffer's Resource.
function M.show()
  if not require("hali.pickers").have_telescope() then
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  local path = info.buffer_path(buf)
  if path == nil then
    vim.notify("hali: :Hali related needs a buffer that holds a file", vim.log.levels.WARN)
    return
  end
  require("hali.cli").run({ "show", path }, function(err, data, envelope)
    if err then
      if envelope and envelope.error.rule == "UNKNOWN_RESOURCE" then
        info.not_cataloged(path)
      else
        vim.notify(err, vim.log.levels.ERROR)
      end
      return
    end
    local resource = data.resource
    local title = text.truncate(text.sanitize(resource.title), TITLE_CHARS)
    local relations = resource.relations or {}
    if #relations == 0 then
      vim.notify("hali: " .. title .. " has no relations", vim.log.levels.INFO)
      return
    end
    -- Only over the buffer it was asked from: never steal the focus from where the user went.
    if vim.api.nvim_get_current_buf() ~= buf then
      return
    end
    require("hali.pickers").resources(relations, {
      entry_maker = require("hali.entry").related,
      prompt_title = "Hali: related to " .. title,
    })
  end)
end

return M
