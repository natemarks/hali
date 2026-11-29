-- The pickers without Telescope: `vim.ui.select` menus over Resources, over the Concept or Type
-- tree, and over the actions of a chosen Resource (spec §10.1). No preview. Every line and
-- prompt is escaped (spec §9.3); every action goes through `hali.open`.
local entry = require("hali.entry")
local text = require("hali.text")

local M = {}

local TITLE_CHARS = 60

--- The actions of a Resource, in menu order, and how `open.run` does each.
local ACTIONS = {
  { "open", "edit" },
  { "open in a vertical split", "vsplit" },
  { "open in a split", "split" },
  { "open in a tab", "tab" },
  { "open with the system opener", "system" },
  { "yank the path", "yank" },
}

local LABELS = {}
for _, action in ipairs(ACTIONS) do
  table.insert(LABELS, action[1])
end

--- The actions menu of a find record; the chosen one runs at once.
function M.actions(record)
  vim.ui.select(LABELS, {
    prompt = "Hali: " .. text.sanitize_cut(record.title, TITLE_CHARS),
    kind = "hali.action",
  }, function(_, index)
    if index == nil or ACTIONS[index] == nil then
      return
    end
    require("hali.open").run(record, ACTIONS[index][2])
  end)
end

--- A menu over `items` (find records, or `show`'s relations when `opts.related`), titled
--- `opts.prompt_title`. Choosing one opens the actions menu of its Resource.
function M.resources(items, opts)
  opts = opts or {}
  local format = opts.related and entry.plain_related or entry.plain
  vim.ui.select(items, {
    prompt = opts.prompt_title or "Hali",
    kind = "hali.resource",
    format_item = function(item)
      return format(item)
    end,
  }, function(item)
    if item == nil then
      return
    end
    local record = opts.related and item.resource or item
    -- After this menu has closed, whatever `vim.ui.select` implementation is in use.
    vim.schedule(function()
      M.actions(record)
    end)
  end)
end

--- A menu over tree rows (`hali.tree`). `opts.kind` is "concept" or "type"; choosing a row calls
--- `opts.on_select(node)`.
function M.vocabulary(rows, opts)
  local tree = require("hali.tree")
  vim.ui.select(rows, {
    prompt = opts.prompt_title or "Hali",
    kind = "hali." .. opts.kind,
    format_item = function(row)
      return (tree.line(row, opts.kind))
    end,
  }, function(row)
    if row == nil then
      return
    end
    opts.on_select(row.node)
  end)
end

return M
