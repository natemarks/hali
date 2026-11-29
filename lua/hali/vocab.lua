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
    chosen = "Hali: Concept ",
    empty = "hali: no Resources tagged %s or a narrower Concept",
  },
  type = {
    list = "types",
    key = "parents",
    flag = "type",
    title = "Hali: Types",
    none = "hali: no Types yet",
    cut = "hali: the Type tree is cut at %d rows",
    chosen = "Hali: Type ",
    empty = "hali: no Resources of Type %s or a subtype",
  },
}

--- The Resources of `node`, in the Resources picker; called right after the tree picker closed.
local function resources_of(kind, node)
  local k = KINDS[kind]
  local label = text.sanitize_cut(node.label, LABEL_CHARS)
  -- The whole title, prefix included, is at most TITLE_CHARS characters.
  local title = k.chosen .. text.truncate(label, TITLE_CHARS - #k.chosen)
  -- Where the user is now: if they move on before `find` answers, no picker steals the focus.
  -- `:enew` over an empty unnamed buffer keeps its number, so entering a buffer, window or tab
  -- page counts as moving on too.
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local moved = false
  local watch = vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TabEnter" }, {
    callback = function()
      moved = true
      return true
    end,
  })
  local function here()
    return not moved
      and vim.api.nvim_get_current_win() == win
      and vim.api.nvim_get_current_buf() == buf
  end
  cli.run({ "find", [k.flag] = node.id }, function(err, data)
    -- Whatever the answer, the watch goes; `:autocmd!` may have removed it already.
    pcall(vim.api.nvim_del_autocmd, watch)
    if err then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    require("hali").show_results(data, title, string.format(k.empty, label), here)
  end)
end

local function open(kind)
  local k = KINDS[kind]
  if not require("hali.pickers").have_telescope() then
    return
  end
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
