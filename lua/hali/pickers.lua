-- Telescope pickers over Resources.
local M = {}

--- A fuzzy picker over find records.
function M.resources(results, opts)
  opts = opts or {}
  if not pcall(require, "telescope") then
    vim.notify("hali: find needs telescope.nvim", vim.log.levels.ERROR)
    return
  end
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local conf = require("telescope.config").values
  local finders = require("telescope.finders")
  local pickers = require("telescope.pickers")
  local entry = require("hali.entry")
  local open = require("hali.open")

  pickers
    .new({}, {
      prompt_title = opts.prompt_title or "Hali",
      finder = finders.new_table({ results = results, entry_maker = entry.make }),
      sorter = conf.generic_sorter({}),
      previewer = require("hali.preview").new(),
      attach_mappings = function(prompt_bufnr, map)
        local function act(how)
          return function()
            local selected = action_state.get_selected_entry()
            if selected == nil then
              return
            end
            actions.close(prompt_bufnr)
            open.run(selected.value, how)
          end
        end
        actions.select_default:replace(act("edit"))
        actions.select_vertical:replace(act("vsplit"))
        actions.select_horizontal:replace(act("split"))
        actions.select_tab:replace(act("tab"))
        map({ "i", "n" }, "<C-o>", act("system"))
        map({ "i", "n" }, "<C-y>", act("yank"))
        return true
      end,
    })
    :find()
end

return M
