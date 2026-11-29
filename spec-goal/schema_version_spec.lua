-- #32 goal map 1a-1e: `schema_version` is checked on exit 0, right after decode and before the
-- shape checks, for describe, find and show. The plugin reads exactly 1. Seen through
-- `cli.run` and the fake `hali`; an error envelope is never checked.
local H = require("spec.helpers")

local DESCRIBE = "cli_find__describe_tags_json"
local FIND = "cli_find__find_json"
local SHOW = "cli_resource__show_json"
local LOCKED = "cli_lock__store_locked_json_envelope"
local ERROR = vim.log.levels.ERROR

local PLUGIN =
  "hali: the hali CLI speaks schema_version 2 and this plugin reads 1: upgrade the plugin"
local CLI =
  "hali: the hali CLI speaks schema_version 0 and this plugin reads 1: upgrade the hali CLI"

--- A golden snapshot's JSON as text, with `schema_version` replaced (nil removes it).
local function with_version(name, version)
  local body = H.snap_json(name)
  body.schema_version = version
  return vim.json.encode(body) .. "\n"
end

--- Run `cli.run(args)` and wait for `on_done`: `{ n, err, data, envelope }`.
local function run(args)
  local got = { n = 0 }
  require("hali.cli").run(args, function(err, data, envelope)
    got.n = got.n + 1
    got.err, got.data, got.envelope = err, data, envelope
  end)
  local ok = vim.wait(5000, function()
    return got.n > 0
  end, 20)
  assert(ok, "on_done was never called for " .. vim.inspect(args))
  return got
end

local CASES = {
  { sub = "describe", args = { "describe" }, golden = DESCRIBE },
  { sub = "find", args = { "find" }, golden = FIND },
  { sub = "show", args = { "show", "/TMP/files/notes.txt" }, golden = SHOW },
}

describe("the schema_version check", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  it("is a constant of cli, and 1", function()
    assert.equal(1, require("hali.cli").SCHEMA_VERSION)
  end)

  for _, case in ipairs(CASES) do
    describe(case.sub .. " (1a-1c)", function()
      it("accepts schema_version 1", function()
        H.serve({ stdout = case.golden })
        local got = run(case.args)
        assert.is_nil(got.err)
        assert.equal(1, got.data.schema_version)
      end)

      it("refuses a schema_version above 1: upgrade the plugin", function()
        H.serve({ stdout_text = with_version(case.golden, 2) })
        local got = run(case.args)
        assert.equal(PLUGIN, got.err)
        assert.is_nil(got.data)
        assert.is_nil(got.envelope)
      end)

      it("names the version it was given, up to 2^31 - 1", function()
        H.serve({ stdout_text = with_version(case.golden, 2147483647) })
        assert.equal(
          "hali: the hali CLI speaks schema_version 2147483647 and this plugin reads 1: upgrade the plugin",
          run(case.args).err
        )
      end)

      it("refuses a schema_version of 0: upgrade the hali CLI", function()
        H.serve({ stdout_text = with_version(case.golden, 0) })
        local got = run(case.args)
        assert.equal(CLI, got.err)
        assert.is_nil(got.data)
        assert.is_nil(got.envelope)
      end)

      for _, bad in ipairs({
        { "missing", nil },
        { "a string", "1" },
        { "a fraction", 1.5 },
        { "negative", -1 },
        { "2^31", 2147483648 },
        { "a boolean", true },
        { "null", vim.NIL },
        { "a list", { 1 } },
      }) do
        it("calls a schema_version that is " .. bad[1] .. " not a result", function()
          H.serve({ stdout_text = with_version(case.golden, bad[2]) })
          local got = run(case.args)
          assert.equal(
            "hali: " .. case.sub .. " printed output that is not a " .. case.sub .. " result",
            got.err
          )
          assert.is_nil(got.data)
          assert.is_nil(got.envelope)
        end)
      end

      it("checks the version before the shape: an unknown version wins over a bad body", function()
        H.serve({ stdout_text = '{"schema_version":2}\n' })
        assert.equal(PLUGIN, run(case.args).err)
        H.serve({ stdout_text = '{"schema_version":0}\n' })
        assert.equal(CLI, run(case.args).err)
      end)

      it("still calls a body that is not JSON, or not an object, not a result", function()
        for _, body in ipairs({ "not json\n", "[1]\n", "2\n", "\n" }) do
          H.serve({ stdout_text = body })
          assert.equal(
            "hali: " .. case.sub .. " printed output that is not a " .. case.sub .. " result",
            run(case.args).err,
            body
          )
        end
      end)
    end)
  end

  describe("an error envelope (1d)", function()
    local function envelope_at(version)
      local body = H.snap_json(LOCKED)
      body.schema_version = version
      return vim.json.encode(body) .. "\n"
    end

    for _, version in ipairs({ 0, 1, 2, 99 }) do
      it("at schema_version " .. version .. " shows its message and returns it", function()
        H.serve({ stderr_text = envelope_at(version), exit = 3 })
        local got = run({ "describe" })
        assert.matches("store lock", got.err, 1, true)
        assert.is_nil(got.data)
        assert.equal(version, got.envelope.schema_version)
        assert.equal("STORE_LOCKED", got.envelope.error.rule)
        assert.is_nil(got.err:find("schema_version", 1, true))
      end)
    end

    it("is not checked for a timeout either", function()
      H.serve({ stdout = DESCRIBE, sleep = 3 })
      require("hali.cli").timeout_ms = 300
      local got = run({ "describe" })
      assert.matches("timed out", got.err, 1, true)
      assert.is_nil(got.err:find("schema_version", 1, true))
    end)
  end)

  describe("the commands (1e)", function()
    local function newer(name)
      H.serve({ stdout_text = with_version(name, 2) })
    end

    it(":Hali find shows the ERROR and opens no picker", function()
      newer(FIND)
      vim.cmd("Hali find")
      assert.equal(PLUGIN, H.wait_note(ERROR, 3000))
      H.settle(200)
      assert.is_false(H.picker_open())
    end)

    it(":Hali concepts and :Hali types show the ERROR and open no picker", function()
      newer(DESCRIBE)
      for _, command in ipairs({ "Hali concepts", "Hali types" }) do
        H.reset_ui()
        vim.cmd(command)
        assert.equal(PLUGIN, H.wait_note(ERROR, 3000), command)
        H.settle(200)
        assert.is_false(H.picker_open(), command)
      end
    end)

    it(":Hali related and :Hali info show the ERROR and open nothing", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout_text = with_version(SHOW, 2) })
      vim.cmd("Hali related")
      assert.equal(PLUGIN, H.wait_note(ERROR, 3000))
      H.reset_ui()
      path = H.edit(H.tmpdir() .. "/r2.txt")
      H.route({ sub = "show", ref = path, stdout_text = with_version(SHOW, 2) })
      vim.cmd("Hali info")
      assert.equal(PLUGIN, H.wait_note(ERROR, 3000))
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.same({}, H.hali_floats())
    end)

    it("shows the other side to upgrade when the CLI is older", function()
      H.serve({ stdout_text = with_version(FIND, 0) })
      vim.cmd("Hali find")
      assert.equal(CLI, H.wait_note(ERROR, 3000))
    end)
  end)
end)
