-- hali.nvim: find Resources from Neovim and show their metadata. Read-only: it only ever runs
-- `hali find` and `hali show`.
local M = {}

--- `opts`: `cmd` (string or list, default "hali") and `max_results` (default 5000).
function M.setup(opts)
  require("hali.config").setup(opts)
end

--- Open the picker over every Resource.
function M.find()
  require("hali.cli").run({ "find" }, function(err, data)
    if err then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    local results = data.results
    if #results == 0 then
      vim.notify("hali: no Resources", vim.log.levels.INFO)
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
    require("hali.pickers").resources(results, { prompt_title = "Hali: Resources" })
  end)
end

--- Show the current buffer's Resource as a floating metadata card.
function M.info()
  require("hali.info").show()
end

M.subcommands = { find = M.find, info = M.info }

--- The `:Hali <subcommand>` entry point.
function M.command(fargs)
  local run = M.subcommands[fargs[1] or ""]
  if run == nil then
    vim.notify("hali: usage: :Hali find|info", vim.log.levels.ERROR)
    return
  end
  run()
end

return M
