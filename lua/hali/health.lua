-- `:checkhealth hali` (spec §10.4): the Neovim version, the hali CLI and the optional plugins.
-- The only process it starts is `hali describe --json`, through `cli.run`; every string from
-- the CLI or the configuration is escaped (spec §9.3) before it is shown.
local cli = require("hali.cli")
local text = require("hali.text")

local M = {}

local function neovim()
  vim.health.start("Neovim")
  local v = vim.version()
  local version = string.format("%d.%d.%d", v.major, v.minor, v.patch)
  if vim.fn.has("nvim-0.12") == 1 then
    vim.health.ok("Neovim " .. version)
  else
    vim.health.error("Neovim " .. version .. " is too old: hali.nvim needs 0.12 or later")
  end
end

--- `cli.run({ "describe" })`, waited for: `err, data, mismatch`.
local function describe()
  local done, err, data, mismatch = false, nil, nil, nil
  cli.run({ "describe" }, function(e, d, _, m)
    done, err, data, mismatch = true, e, d, m
  end)
  -- cli.run gives up after its own timeout; the two seconds are for the answer to arrive.
  vim.wait(cli.timeout_ms + 2000, function()
    return done
  end, 20)
  if not done then
    return "hali: describe gave no answer", nil
  end
  return err, data, mismatch
end

local function hali_cli()
  vim.health.start("hali CLI")
  local cmd = require("hali.config").get().cmd
  local name = type(cmd) == "table" and cmd[1] or cmd
  local shown = "`" .. text.sanitize(name) .. "`"
  -- A name Vim cannot take (a NUL in it) is not an executable either.
  local ok, path = pcall(vim.fn.exepath, name)
  if not ok or type(path) ~= "string" or path == "" then
    vim.health.error(shown .. " is not an executable on $PATH", {
      "Install the hali CLI (see the README), or name it: "
        .. '`require("hali").setup({ cmd = "/path/to/hali" })`',
    })
    vim.health.info("`hali describe --json` is skipped: there is no hali CLI to run")
    return
  end
  vim.health.ok(shown .. " is " .. text.sanitize(path))

  local err, data, mismatch = describe()
  if err ~= nil then
    -- cli.run's messages are sanitised already. A schema_version mismatch is told by cli.run's
    -- marker, never by the text: an error envelope may say anything.
    if mismatch ~= nil then
      vim.health.error(err)
    else
      vim.health.error("`hali describe --json` failed: " .. err)
    end
    return
  end
  vim.health.ok(
    string.format(
      "`hali describe --json` succeeds: schema_version %d (this plugin reads %d), core %s",
      data.schema_version,
      cli.SCHEMA_VERSION,
      text.sanitize(data.core_version)
    )
  )
end

local function optional()
  vim.health.start("Optional")
  if pcall(require, "telescope") then
    vim.health.ok("telescope.nvim is installed: the pickers use Telescope, with previews")
  else
    vim.health.warn(
      "telescope.nvim is not installed: the pickers use vim.ui.select, with no preview"
    )
  end
  if pcall(require, "nvim-web-devicons") then
    vim.health.ok("nvim-web-devicons is installed: the Telescope pickers show file icons")
  else
    vim.health.info("nvim-web-devicons is not installed: the pickers show no file icons")
  end
end

function M.check()
  neovim()
  hali_cli()
  optional()
end

return M
