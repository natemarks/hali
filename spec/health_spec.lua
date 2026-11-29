-- #32 goal map 2a-2f: `:checkhealth hali`. Seen through the checkhealth buffer (the lines
-- `- <icon> OK|WARNING|ERROR <text>`, or `- <text>` for an info item) and the fake `hali`'s
-- argv log: the only call is `describe --json`.
local H = require("spec.helpers")

local DESCRIBE = "cli_find__describe_tags_json"
local LOCKED = "cli_lock__store_locked_json_envelope"

local SUCCEEDS =
  "`hali describe --json` succeeds: schema_version 1 (this plugin reads 1), core 0.1.0"

local function version()
  local v = vim.version()
  return string.format("%d.%d.%d", v.major, v.minor, v.patch)
end

--- Whether a line is a top-level ERROR item.
local function has_error(lines)
  for _, line in ipairs(lines) do
    if line:match("^%-%s+%S+%s+ERROR%s") then
      return line
    end
  end
  return nil
end

local function describe_with(version_number)
  local body = H.snap_json(DESCRIBE)
  body.schema_version = version_number
  return vim.json.encode(body) .. "\n"
end

describe(":checkhealth hali", function()
  before_each(function()
    H.reset()
    package.loaded["nvim-web-devicons"] = nil
  end)
  after_each(function()
    package.loaded["nvim-web-devicons"] = nil
    H.cleanup()
  end)

  describe("with the hali CLI on $PATH (2a)", function()
    it("reports Neovim, the binary, the schema_version and the optional plugins", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      assert.is_truthy(H.health_line(lines, "OK", "Neovim " .. version()), text)
      assert.is_truthy(H.health_line(lines, "OK", "`hali` is " .. H.fake), text)
      assert.is_truthy(H.health_line(lines, "OK", SUCCEEDS), text)
      assert.is_truthy(H.health_line(lines, "OK", "telescope.nvim"), text)
      assert.is_nil(has_error(lines), text)
      assert.is_nil(text:find("WARNING", 1, true), text)
      for _, section in ipairs({ "Neovim ~", "hali CLI ~", "Optional ~" }) do
        assert.is_truthy(vim.tbl_contains(lines, section), section .. " is missing from:\n" .. text)
      end
    end)

    it("spawns only describe --json", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE })
      H.checkhealth()
      assert.same({ "describe\t--json" }, H.argv_lines())
    end)

    it("reads the binary's name from the first item of a cmd list", function()
      H.setup({ cmd = { H.fake } })
      H.serve({ stdout = DESCRIBE })
      local lines = H.checkhealth()
      assert.is_truthy(
        H.health_line(lines, "OK", "`" .. H.fake .. "` is " .. H.fake),
        table.concat(lines, "\n")
      )
      assert.is_truthy(H.health_line(lines, "OK", SUCCEEDS))
      assert.same({ "describe\t--json" }, H.argv_lines())
    end)

    it("spawns through nothing but the plugin's own describe call", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE })
      local watch = H.watch_spawns()
      local ok, err = pcall(H.checkhealth)
      local spawned = watch.spawned()
      watch.restore()
      assert.is_true(ok, err)
      assert.equal(1, #spawned, vim.inspect(spawned))
      assert.matches("describe --json", spawned[1], 1, true)
    end)
  end)

  describe("without the binary (2b)", function()
    for _, cmd in ipairs({ "/nonexistent/hali", "hali-no-such-binary-xyz" }) do
      it("says " .. cmd .. " is not an executable, skips describe and spawns nothing", function()
        H.setup({ cmd = cmd })
        H.serve({ stdout = DESCRIBE })
        local watch = H.watch_spawns()
        local ok, lines = pcall(H.checkhealth)
        local spawned = watch.spawned()
        watch.restore()
        assert.is_true(ok, lines)
        local text = table.concat(lines, "\n")
        assert.is_truthy(
          H.health_line(lines, "ERROR", "`" .. cmd .. "` is not an executable on $PATH"),
          text
        )
        assert.is_truthy(H.health_line(lines, "INFO", "describe"), text)
        assert.is_truthy(H.health_line(lines, "INFO", "skipped"), text)
        -- Advice for the user: how to name the binary.
        assert.is_truthy(text:find("setup(", 1, true), text)
        assert.is_nil(text:find("succeeds", 1, true), text)
        assert.same({}, spawned)
        assert.same({}, H.argv_lines())
      end)
    end
  end)

  describe("when describe fails (2c)", function()
    it("shows the CLI's error envelope", function()
      H.setup({ cmd = "hali" })
      H.serve({ stderr = LOCKED, exit = 3 })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      local line = H.health_line(lines, "ERROR", "`hali describe --json` failed: hali: ")
      assert.is_truthy(line, text)
      assert.matches("store lock", line, 1, true)
      assert.is_nil(text:find("succeeds", 1, true), text)
      assert.same({ "describe\t--json" }, H.argv_lines())
    end)

    it("sanitises what the CLI printed", function()
      H.setup({ cmd = "hali" })
      local envelope = H.snap_json(LOCKED)
      envelope.error.message = "bad\27[31m\nline\u{202e}x"
      H.serve({ stderr_text = vim.json.encode(envelope) .. "\n", exit = 3 })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      assert.is_truthy(text:find("bad\\u{1b}[31m\\u{a}line\\u{202e}x", 1, true), text)
      assert.is_nil(text:find("\27", 1, true), "a raw escape character was shown")
      assert.is_nil(text:find("\u{202e}", 1, true), "a raw bidi control was shown")
    end)

    it("sanitises the core version of an answer that succeeds", function()
      H.setup({ cmd = "hali" })
      local body = H.snap_json(DESCRIBE)
      body.core_version = "0.1\27[0m\u{202e}"
      H.serve({ stdout_text = vim.json.encode(body) .. "\n" })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      assert.is_truthy(text:find("core 0.1\\u{1b}[0m\\u{202e}", 1, true), text)
      assert.is_nil(text:find("\27", 1, true))
    end)

    it("shows plain stderr, sanitised, when there is no envelope", function()
      H.setup({ cmd = "hali" })
      H.serve({ stderr_text = "boom\27[0m\n", exit = 2 })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      assert.is_truthy(
        H.health_line(
          lines,
          "ERROR",
          "`hali describe --json` failed: hali: describe failed (exit 2)"
        ),
        text
      )
      assert.is_truthy(text:find("boom\\u{1b}[0m", 1, true), text)
      assert.is_nil(text:find("\27", 1, true))
    end)

    it("says it timed out, within the timeout plus two seconds", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE, sleep = 3 })
      require("hali.cli").timeout_ms = 300
      local started = vim.uv.hrtime()
      local lines = H.checkhealth()
      local seconds = (vim.uv.hrtime() - started) / 1e9
      assert.is_truthy(
        H.health_line(lines, "ERROR", "`hali describe --json` failed: hali: describe timed out"),
        table.concat(lines, "\n")
      )
      assert.is_true(seconds < 2.3, "took " .. seconds .. " s")
    end)

    it("says describe printed no describe result for another answer", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout_text = '{"schema_version":1}\n' })
      local lines = H.checkhealth()
      assert.is_truthy(
        H.health_line(
          lines,
          "ERROR",
          "`hali describe --json` failed: hali: describe printed output that is not a describe result"
        ),
        table.concat(lines, "\n")
      )
    end)
  end)

  describe("a schema_version mismatch (2d)", function()
    it("says to upgrade the plugin when the CLI is newer", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout_text = describe_with(2) })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      local line = H.health_line(lines, "ERROR", "upgrade the plugin")
      assert.is_truthy(line, text)
      assert.matches("schema_version 2", line, 1, true)
      assert.is_nil(text:find("succeeds", 1, true), text)
    end)

    it("says to upgrade the hali CLI when the CLI is older", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout_text = describe_with(0) })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      local line = H.health_line(lines, "ERROR", "upgrade the hali CLI")
      assert.is_truthy(line, text)
      assert.matches("schema_version 0", line, 1, true)
      assert.is_nil(text:find("succeeds", 1, true), text)
    end)
  end)

  describe("what the checkhealth lines are made of (review)", function()
    --- The text after the level marker of the ERROR item that holds `needle`.
    local function error_text(lines, needle)
      local line = H.health_line(lines, "ERROR", needle)
      return line and line:match("ERROR%s+(.*)$")
    end

    it("shows exactly the mismatch line for a real schema_version mismatch (exit 0)", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout_text = describe_with(2) })
      local lines = H.checkhealth()
      assert.equal(
        "hali: the hali CLI speaks schema_version 2 and this plugin reads 1: upgrade the plugin",
        error_text(lines, "upgrade the plugin"),
        table.concat(lines, "\n")
      )
      H.reset_ui()
      H.serve({ stdout_text = describe_with(0) })
      lines = H.checkhealth()
      assert.equal(
        "hali: the hali CLI speaks schema_version 0 and this plugin reads 1: upgrade the hali CLI",
        error_text(lines, "upgrade the hali CLI"),
        table.concat(lines, "\n")
      )
    end)

    it("does not take an error envelope that mimics the mismatch text for a mismatch", function()
      H.setup({ cmd = "hali" })
      local envelope = H.snap_json(LOCKED)
      envelope.error.message =
        "the hali CLI speaks schema_version 2 and this plugin reads 1: upgrade the plugin"
      H.serve({ stderr_text = vim.json.encode(envelope) .. "\n", exit = 3 })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      assert.is_truthy(
        H.health_line(
          lines,
          "ERROR",
          "`hali describe --json` failed: hali: the hali CLI speaks schema_version 2"
        ),
        text
      )
    end)

    it("shows a hostile name that is not an executable, escaped", function()
      H.setup({ cmd = "/tmp/x\u{202e}/hali\n" })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      assert.is_truthy(
        H.health_line(lines, "ERROR", "`/tmp/x\\u{202e}/hali\\u{a}` is not an executable"),
        text
      )
      assert.is_nil(text:find("\u{202e}", 1, true), "a raw bidi control was shown")
      assert.same({}, H.argv_lines())
    end)

    it("shows the name and the path of an executable escaped", function()
      local dir = H.tmpdir() .. "/we\u{202e}ird"
      vim.fn.mkdir(dir, "p")
      assert(vim.uv.fs_symlink(H.fake, dir .. "/hali"))
      H.setup({ cmd = dir .. "/hali" })
      H.serve({ stdout = DESCRIBE })
      local lines = H.checkhealth()
      local text = table.concat(lines, "\n")
      assert.is_truthy(H.health_line(lines, "OK", "we\\u{202e}ird/hali` is "), text)
      assert.is_nil(text:find("\u{202e}", 1, true), "a raw bidi control was shown")
    end)

    it("says describe gave no answer when the CLI ignores the termination signal", function()
      local script = H.write(H.tmpdir() .. "/stubborn", "#!/bin/sh\ntrap '' TERM\nsleep 4\n")
      vim.uv.fs_chmod(script, 493)
      H.setup({ cmd = script })
      require("hali.cli").timeout_ms = 200
      local started = vim.uv.hrtime()
      local lines = H.checkhealth()
      local seconds = (vim.uv.hrtime() - started) / 1e9
      assert.is_truthy(
        H.health_line(
          lines,
          "ERROR",
          "`hali describe --json` failed: hali: describe gave no answer"
        ),
        table.concat(lines, "\n")
      )
      assert.is_true(seconds < 3.5, "took " .. seconds .. " s")
    end)
  end)

  describe("the optional plugins (2e)", function()
    it("warns that the pickers use vim.ui.select when Telescope is missing", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE })
      local lines
      H.without_telescope(function()
        lines = H.checkhealth()
      end)
      local text = table.concat(lines, "\n")
      assert.is_truthy(
        H.health_line(
          lines,
          "WARNING",
          "telescope.nvim is not installed: the pickers use vim.ui.select, with no preview"
        ),
        text
      )
      assert.is_nil(has_error(lines), text)
      -- The WARNING is the only thing the missing Telescope costs: describe still runs.
      assert.is_truthy(H.health_line(lines, "OK", SUCCEEDS), text)
    end)

    it("mentions nvim-web-devicons as an info item when it is missing", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE })
      local lines = H.checkhealth()
      assert.is_truthy(H.health_line(lines, "INFO", "nvim-web-devicons"), table.concat(lines, "\n"))
    end)

    it("says OK for nvim-web-devicons when it is installed", function()
      package.loaded["nvim-web-devicons"] = {
        get_icon = function()
          return "@", "HaliSpecIcon"
        end,
      }
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE })
      local lines = H.checkhealth()
      assert.is_truthy(H.health_line(lines, "OK", "nvim-web-devicons"), table.concat(lines, "\n"))
    end)
  end)

  describe("an old Neovim", function()
    it("is an ERROR in the Neovim section", function()
      H.setup({ cmd = "hali" })
      H.serve({ stdout = DESCRIBE })
      H.stub_has("nvim-0.12")
      local lines = H.checkhealth()
      H.restore_has()
      assert.is_truthy(
        H.health_line(
          lines,
          "ERROR",
          "Neovim " .. version() .. " is too old: hali.nvim needs 0.12 or later"
        ),
        table.concat(lines, "\n")
      )
    end)
  end)

  describe("the module (2f)", function()
    local function source()
      return table.concat(vim.fn.readfile(H.root .. "/lua/hali/health.lua"), "\n")
    end

    it("exists and has check()", function()
      assert.equal(1, vim.fn.filereadable(H.root .. "/lua/hali/health.lua"))
      assert.equal("function", type(require("hali.health").check))
    end)

    it("needs no Telescope", function()
      local text = source()
      assert.is_nil(text:find('require("telescope', 1, true))
      assert.is_nil(text:find("require('telescope", 1, true))
      assert.is_nil(text:find("hali.pickers", 1, true))
    end)

    it("starts a process only through cli.run, and reports only through vim.health", function()
      local text = source()
      assert.is_truthy(text:find("cli.run", 1, true), "health.lua never calls cli.run")
      assert.is_truthy(text:find("vim.health.", 1, true))
      for _, forbidden in ipairs({
        "vim.system",
        "vim.fn.system",
        "systemlist",
        "jobstart",
        "io.popen",
        "os.execute",
        "uv.spawn",
        "vim.uv.spawn",
        "vim.loop",
      }) do
        assert.is_nil(text:find(forbidden, 1, true), "health.lua uses " .. forbidden)
      end
    end)
  end)
end)
