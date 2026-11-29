-- Telescope pickers over Resources, and over the Concept or Type tree.
local M = {}

local function have_telescope()
  if pcall(require, "telescope") then
    return true
  end
  vim.notify("hali: the pickers need telescope.nvim", vim.log.levels.ERROR)
  return false
end

--- A fuzzy picker over find records. `opts.entry_maker` turns an item of `results` into an
--- entry whose value is a find record (default `entry.make`).
function M.resources(results, opts)
  opts = opts or {}
  if not have_telescope() then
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
      finder = finders.new_table({
        results = results,
        entry_maker = opts.entry_maker or entry.make,
      }),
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

--- A fuzzy picker over tree rows (`hali.tree`), with no previewer. `opts.kind` is "concept" or
--- "type"; `<CR>`, `<C-v>`, `<C-x>` and `<C-t>` close it and call `opts.on_select(node)`.
function M.vocabulary(rows, opts)
  if not have_telescope() then
    return
  end
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local conf = require("telescope.config").values
  local finders = require("telescope.finders")
  local pickers = require("telescope.pickers")
  local text = require("hali.text")
  local tree = require("hali.tree")

  local function make(row)
    local node = row.node
    local ordinal = { text.sanitize(node.label), text.sanitize(node.id) }
    for _, alt in ipairs(type(node.alt_labels) == "table" and node.alt_labels or {}) do
      table.insert(ordinal, text.sanitize(alt))
    end
    return {
      value = row,
      ordinal = table.concat(ordinal, " "),
      display = function(_)
        return tree.line(row, opts.kind)
      end,
    }
  end

  pickers
    .new({}, {
      prompt_title = opts.prompt_title or "Hali",
      finder = finders.new_table({ results = rows, entry_maker = make }),
      sorter = conf.generic_sorter({}),
      previewer = false,
      attach_mappings = function(prompt_bufnr)
        local function choose()
          local selected = action_state.get_selected_entry()
          if selected == nil then
            return
          end
          actions.close(prompt_bufnr)
          opts.on_select(selected.value.node)
        end
        actions.select_default:replace(choose)
        actions.select_vertical:replace(choose)
        actions.select_horizontal:replace(choose)
        actions.select_tab:replace(choose)
        return true
      end,
    })
    :find()
end

return M
