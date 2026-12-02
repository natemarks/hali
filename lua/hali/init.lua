-- hali.nvim: find Resources from Neovim, browse its Concepts, Types and relations, and show
-- their metadata. Read-only: it only ever runs `hali describe`, `hali find` and `hali show`.
local M = {}

--- Whether this Neovim is 0.12 or later; an ERROR, once per call, when it is not.
local function supported()
  if vim.fn.has("nvim-0.12") == 1 then
    return true
  end
  local v = vim.version()
  vim.notify(
    string.format(
      "hali: hali.nvim needs Neovim 0.12 or later; this is %d.%d.%d",
      v.major,
      v.minor,
      v.patch
    ),
    vim.log.levels.ERROR
  )
  return false
end

--- `opts`: `cmd` (string or list, default "hali") and `max_results` (default 5000).
function M.setup(opts)
  if not supported() then
    return
  end
  require("hali.config").setup(opts)
end

--- The Resources picker over a find result titled `title`: `empty` (INFO) when it holds none,
--- and a WARN when it was truncated. `here` (optional) says whether the user is still where the
--- list was asked from: when not, the notifications are still given but no picker opens.
function M.show_results(data, title, empty, here)
  local results = data.results
  if #results == 0 then
    vim.notify(empty, vim.log.levels.INFO)
    return
  end
  if data.truncated then
    vim.notify(
      string.format(
        "hali: showing %d of %d Resources; raise max_results in setup()",
        #results,
        data.total or #results
      ),
      vim.log.levels.WARN
    )
  end
  if here ~= nil and not here() then
    return
  end
  require("hali.pickers").resources(results, { prompt_title = title })
end

--- Open the picker over every Resource.
function M.find()
  require("hali.cli").run({ "find" }, function(err, data)
    if err then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    M.show_results(data, "Hali: Resources", "hali: no Resources")
  end)
end

--- Open the Concept tree; a Concept opens its Resources.
function M.concepts()
  require("hali.vocab").concepts()
end

--- Open the Type tree; a Type opens its Resources.
function M.types()
  require("hali.vocab").types()
end

--- Open the picker over the Resources related to the current buffer's Resource.
function M.related()
  require("hali.related").show()
end

--- Show the current buffer's Resource as a floating metadata card.
function M.info()
  require("hali.info").show()
end

M.subcommands = {
  find = M.find,
  concepts = M.concepts,
  types = M.types,
  related = M.related,
  info = M.info,
}

--- The `:Hali <subcommand>` entry point.
function M.command(fargs)
  if not supported() then
    return
  end
  local run = M.subcommands[fargs[1] or ""]
  if run == nil then
    vim.notify("hali: usage: :Hali find|concepts|types|related|info", vim.log.levels.ERROR)
    return
  end
  run()
end

return M
