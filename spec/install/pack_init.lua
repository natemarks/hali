-- #32 goal map 6: the `vim.pack` install smoke test, `nvim --headless -u spec/install/pack_init.lua`.
--
-- It installs hali.nvim with the README's `vim.pack` line, from a scratch git repo that stands in
-- for GitHub (the runner sets git up through `url.<file>.insteadOf` and tags the repo `v0.1.0`),
-- then asserts what a user would see once Neovim has started. The environment contract is the one
-- of `lazy_init.lua`: HALI_INSTALL_RESULT (`ok` on its first line, or `fail: <reason>` lines),
-- isolated XDG dirs, GIT_CONFIG_GLOBAL and GIT_ALLOW_PROTOCOL=file are required.
--
-- The one deviation from the README line is `{ confirm = false }`: headless, there is nobody to
-- answer the confirmation prompt.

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

--- What a user sees once Neovim has started: plugin/ files are sourced by now.
local function assertions()
  local infos = vim.pack.get({ "hali" })
  if not check(#infos == 1, "vim.pack does not know exactly one plugin named hali") then
    return
  end
  local install_dir = real(infos[1].path)
  check(
    install_dir:find(real(vim.env.XDG_DATA_HOME), 1, true) == 1,
    "hali is installed outside XDG_DATA_HOME: " .. install_dir
  )
  check(
    vim.uv.fs_stat(install_dir .. "/doc/hali.txt") ~= nil,
    "the installed plugin has no doc/hali.txt"
  )

  -- The version range `0.x` resolved to the tag the scratch repo carries.
  local described =
    vim.fn.system({ "git", "-C", install_dir, "describe", "--tags", "--exact-match" })
  check(
    vim.trim(described) == "v0.1.0",
    "the installed hali is not at the v0.1.0 tag: " .. vim.trim(described)
  )

  -- Telescope is optional: nothing installed it.
  check(not pcall(require, "telescope"), "telescope can be required")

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

  -- `:help hali` and `:help :Hali` open the installed doc, inside vim.pack's install dir.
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
    -- The README line, with `confirm = false` for the headless run.
    vim.pack.add({
      { src = "https://github.com/natemarks/hali", version = vim.version.range("0.x") },
    }, { confirm = false })
  end)
end

if #failures > 0 then
  finish()
else
  -- plugin/ files of an added plugin are sourced after init.lua, before VimEnter.
  vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
      guarded(assertions)
      finish()
    end,
  })
end
