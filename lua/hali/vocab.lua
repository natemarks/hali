-- `:Hali concepts` and `:Hali types`: the Concept or Type tree from `hali describe`, then the
-- Resources of the chosen node from `hali find --tag=<id>` or `--type=<id>` (spec §10.1).
local cli = require("hali.cli")
local text = require("hali.text")
local tree = require("hali.tree")

local M = {}

local TITLE_CHARS = 60
local LABEL_CHARS = 120

local KINDS = {
  concept = {
    list = "concepts",
    key = "broader",
    flag = "tag",
    title = "Hali: Concepts",
    none = "hali: no Concepts yet",
    cut = "hali: the Concept tree is cut at %d rows",
    chosen = "Hali: Concept %s",
    empty = "hali: no Resources tagged %s or a narrower Concept",
  },
  type = {
    list = "types",
    key = "parents",
    flag = "type",
    title = "Hali: Types",
    none = "hali: no Types yet",
    cut = "hali: the Type tree is cut at %d rows",
    chosen = "Hali: Type %s",
    empty = "hali: no Resources of Type %s or a subtype",
  },
}

--- The Resources of `node`, in the Resources picker.
local function resources_of(kind, node)
  local k = KINDS[kind]
  local label = text.sanitize(node.label)
  cli.run({ "find", [k.flag] = node.id }, function(err, data)
    if err then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    require("hali").show_results(
      data,
      string.format(k.chosen, text.truncate(label, TITLE_CHARS)),
      string.format(k.empty, text.truncate(label, LABEL_CHARS))
    )
  end)
end

local function open(kind)
  local k = KINDS[kind]
  cli.run({ "describe" }, function(err, data)
    if err then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    local nodes = data[k.list]
    if #nodes == 0 then
      vim.notify(k.none, vim.log.levels.INFO)
      return
    end
    local rows, truncated = tree.rows(nodes, k.key)
    if truncated then
      vim.notify(string.format(k.cut, tree.MAX_ROWS), vim.log.levels.WARN)
    end
    require("hali.pickers").vocabulary(rows, {
      kind = kind,
      prompt_title = k.title,
      on_select = function(node)
        resources_of(kind, node)
      end,
    })
  end)
end

--- The Concept tree, then the Resources of a Concept and its narrower Concepts.
function M.concepts()
  open("concept")
end

--- The Type tree, then the Resources of a Type and its subtypes.
function M.types()
  open("type")
end

return M
