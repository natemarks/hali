-- #32 goal map 6: the lazy.nvim install smoke test, `nvim --headless -u spec/install/lazy_init.lua`.
--
-- It installs hali.nvim with the README's lazy.nvim line, from a scratch git repo that stands in
-- for GitHub (the runner sets git up through `url.<file>.insteadOf`), then asserts what a user
-- would see. The runner (`make lua-install-test`) owns the environment; this file refuses to run
-- unless it is isolated, and reports through a file, never through the exit status alone:
--
--   HALI_INSTALL_RESULT  a file this init writes: `ok` on its first line, or `fail: <reason>`
--                        lines. The runner reads it, then deletes it.
--   HALI_LAZY_DIR        the lazy.nvim checkout (default `.deps/lazy.nvim`)
--   XDG_{CONFIG,DATA,STATE,CACHE}_HOME, GIT_CONFIG_GLOBAL, GIT_ALLOW_PROTOCOL=file:
--                        required, so nothing real is read or written and no network is used.
--
-- It puts the fake `hali` first on $PATH itself, so no real hali store is ever touched.

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local result_path = vim.env.HALI_INSTALL_RESULT

if result_path == nil or result_path == "" then
  io.stderr:write("HALI_INSTALL_RESULT must name the result file\n")
  vim.cmd("cquit 2")
end

local failures = {}

local function fail(message)
  table.insert(failures, "fail: " .. message)
end

local function check(condition, message)
  if not condition then
    fail(message)
  end
  return condition
end

local function finish()
  local lines = #failures == 0 and { "ok" } or failures
  vim.fn.writefile(lines, result_path)
  vim.cmd("qall!")
end

--- Run `fn`; a Lua error is a failure, never a silent pass.
local function guarded(fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then
    fail("error: " .. tostring(err))
  end
end

-- ---- refuse to run outside an isolated environment ---------------------------------------------

local function isolated()
  for _, name in ipairs({
    "XDG_CONFIG_HOME",
    "XDG_DATA_HOME",
    "XDG_STATE_HOME",
    "XDG_CACHE_HOME",
    "GIT_CONFIG_GLOBAL",
  }) do
    if vim.env[name] == nil or vim.env[name] == "" then
      fail("refusing to run: " .. name .. " is not set (run it through make lua-install-test)")
      return false
    end
  end
  if vim.env.GIT_ALLOW_PROTOCOL ~= "file" then
    fail("refusing to run: GIT_ALLOW_PROTOCOL must be file, so nothing reaches the network")
    return false
  end
  if vim.fn.stdpath("data"):find(vim.env.XDG_DATA_HOME, 1, true) ~= 1 then
    fail("refusing to run: stdpath('data') is not under XDG_DATA_HOME")
    return false
  end
  return true
end

-- ---- the fake hali -----------------------------------------------------------------------------

vim.env.PATH = root .. "/spec/fixtures:" .. vim.env.PATH
vim.env.HALI_FAKE_STDOUT = root .. "/tests/snapshots/cli_find__describe_tags_json.snap"
vim.env.HALI_FAKE_LOG = nil

--- The lines of the current buffer.
local function buffer_text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

--- `path` with symlinks resolved.
local function real(path)
  return vim.uv.fs_realpath(path) or path
end

local function assertions()
  -- The README line installed the plugin where lazy.nvim keeps plugins.
  local Config = require("lazy.core.config")
  local plugin = Config.plugins["hali"]
  if not check(plugin ~= nil, "lazy.nvim does not know a plugin named hali") then
    return
  end
  local install_dir = real(plugin.dir)
  check(
    install_dir:find(real(vim.env.XDG_DATA_HOME), 1, true) == 1,
    "hali is installed outside XDG_DATA_HOME: " .. install_dir
  )
  check(
    vim.uv.fs_stat(plugin.dir .. "/doc/hali.txt") ~= nil,
    "the installed plugin has no doc/hali.txt"
  )

  -- The root lazy.lua packspec was read: the README line sets no opts, so an `opts` table
  -- (`nil` without the packspec) can only come from `opts = {}` there, and setup({}) ran.
  check(
    type(plugin.opts) == "table" and next(plugin.opts) == nil,
    "the merged opts of hali is not {}: " .. vim.inspect(plugin.opts)
  )

  -- Telescope is an optional dependency: it is not installed.
  check(
    Config.plugins["telescope.nvim"] == nil,
    "lazy.nvim installed telescope.nvim, an optional dependency"
  )
  check(
    vim.uv.fs_stat(vim.fn.stdpath("data") .. "/lazy/telescope.nvim") == nil,
    "telescope.nvim is on disk"
  )
  check(not pcall(require, "telescope"), "telescope can be required")

  -- `:Hali` exists, and so does the module setup() ran in.
  check(vim.fn.exists(":Hali") == 2, ":Hali is not defined")

  -- `:checkhealth hali`: no ERROR, and the schema_version line.
  vim.cmd("checkhealth hali")
  local health = buffer_text()
  check(not health:find("ERROR", 1, true), ":checkhealth hali has an ERROR:\n" .. health)
  check(
    health:find("OK `hali describe --json` succeeds: schema_version 1", 1, true) ~= nil,
    ":checkhealth hali has no OK line with schema_version 1:\n" .. health
  )
  vim.cmd("silent! bwipeout!")

  -- `:help hali` and `:help :Hali` open the installed doc, inside lazy.nvim's install dir.
  for _, topic in ipairs({ "hali", ":Hali" }) do
    local ok, err = pcall(vim.cmd, "help " .. topic)
    if check(ok, ":help " .. topic .. " failed: " .. tostring(err)) then
      local name = real(vim.api.nvim_buf_get_name(0))
      check(
        name == install_dir .. "/doc/hali.txt",
        ":help " .. topic .. " opened " .. name .. ", not the installed doc"
      )
      check(vim.bo.filetype == "help", ":help " .. topic .. " did not open a help buffer")
      vim.cmd("helpclose")
    end
  end
end

if isolated() then
  guarded(function()
    local lazy_dir = vim.env.HALI_LAZY_DIR
    if lazy_dir == nil or lazy_dir == "" then
      lazy_dir = root .. "/.deps/lazy.nvim"
    end
    if not check(vim.uv.fs_stat(lazy_dir) ~= nil, "no lazy.nvim at " .. lazy_dir) then
      return
    end
    vim.opt.rtp:prepend(lazy_dir)

    -- The README line, verbatim, with the options that keep the run offline and quiet.
    require("lazy").setup({ { "natemarks/hali", version = "*" } }, {
      rocks = { enabled = false },
      checker = { enabled = false },
      change_detection = { enabled = false },
    })

    assertions()
  end)
end

finish()
