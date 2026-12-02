-- #32 goal map 6: the lazy.nvim install smoke test, `nvim --headless -u spec/install/lazy_init.lua`.
--
-- It installs hali.nvim with the README's lazy.nvim line, from a scratch git repo that stands in
-- for GitHub (the runner sets git up through `url.<file>.insteadOf`), then asserts what a user
-- would see. The runner (`make lua-install-test`) owns the environment; this file refuses to run
-- unless it is isolated, and reports through a file, never through the exit status alone:
--
--   HALI_INSTALL_RESULT  a file this init writes: `ok` on its first line, or `fail: <reason>`
--                        lines. The runner reads it; its EXIT trap removes it with the scratch
--                        directory.
--   HALI_LAZY_DIR        the lazy.nvim checkout (default `.deps/lazy.nvim`)
--   XDG_{CONFIG,DATA,STATE,CACHE}_HOME, GIT_CONFIG_GLOBAL, HALI_INSTALL_RESULT: required, and
--                        all under ONE scratch directory named `hali-install-test.*`; the init
--                        refuses to run (exit 2, nothing written) otherwise.
--   GIT_ALLOW_PROTOCOL=file: required, so no network is used.
--
-- It puts the fake `hali` first on $PATH itself, so no real hali store is ever touched.

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local result_path = vim.env.HALI_INSTALL_RESULT

-- ---- refuse to run outside the runner's scratch directory, before anything is written ----------

--- The scratch directory of `path`: itself or its nearest ancestor named `hali-install-test.*`.
local function scratch_of(path)
  path = vim.fs.normalize(path)
  if vim.fs.basename(path):find("^hali%-install%-test%.") then
    return path
  end
  for parent in vim.fs.parents(path) do
    if vim.fs.basename(parent):find("^hali%-install%-test%.") then
      return parent
    end
  end
  return nil
end

--- A reason to refuse, or nil: every variable is set, and all lie under ONE scratch directory.
local function refusal()
  local scratch
  for _, var in ipairs({
    "XDG_CONFIG_HOME",
    "XDG_DATA_HOME",
    "XDG_STATE_HOME",
    "XDG_CACHE_HOME",
    "GIT_CONFIG_GLOBAL",
    "HALI_INSTALL_RESULT",
  }) do
    local value = vim.env[var]
    if value == nil or value == "" then
      return var .. " is not set (run it through make lua-install-test)"
    end
    local dir = scratch_of(value)
    if dir == nil then
      return var .. " is not under a scratch directory named hali-install-test.*: " .. value
    end
    if scratch ~= nil and dir ~= scratch then
      return var .. " is under " .. dir .. ", not under " .. scratch .. " like the others"
    end
    scratch = dir
  end
  return nil
end

do
  local why = refusal()
  if why ~= nil then
    io.stderr:write("refusing to run: " .. why .. "\n")
    vim.cmd("cquit 2")
    return
  end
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
  local lines = { "ok" }
  if #failures > 0 then
    -- One reason can span lines, and a "\n" inside a list item would be written as a NUL byte
    -- (grep then says "binary file matches"): split, and show a NUL as text.
    lines = {}
    for _, failure in ipairs(failures) do
      for _, line in ipairs(vim.split(failure, "\n", { plain = true })) do
        table.insert(lines, (line:gsub("%z", "\\0")))
      end
    end
  end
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

-- ---- the rest of the isolation ----------------------------------------------------------------

local function isolated()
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
      -- The tag is in the installed doc/tags (from a help buffer, taglist reads the help tags).
      local tag = topic == "hali" and "^hali$" or "^:Hali$"
      local found = false
      for _, entry in ipairs(vim.fn.taglist(tag)) do
        if real(entry.filename) == install_dir .. "/doc/hali.txt" then
          found = true
        end
      end
      check(found, "no tag " .. tag .. " from the installed " .. install_dir .. "/doc/tags")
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
