-- #30 goal map 1a-1c: `cli.run` runs `show` (and still `find`), refuses everything else, and
-- reports show failures. Seen through `require("hali.cli").run` and the fake `hali`'s argv log.
local H = require("spec.helpers")

local SHOW = "cli_resource__show_json"
local SHOW_ID = "018bcfe5-6801-710a-adec-89025cc1beeb"

--- Run `cli.run(args)` and wait for `on_done`. Returns `{ handle, err, data, envelope, n }`.
local function run(args)
  local got = { n = 0 }
  local cli = require("hali.cli")
  got.handle = cli.run(args, function(err, data, envelope)
    got.n = got.n + 1
    got.err, got.data, got.envelope = err, data, envelope
    got.fast = vim.in_fast_event()
  end)
  local ok = vim.wait(5000, function()
    return got.n > 0
  end, 20)
  assert(ok, "on_done was never called for " .. vim.inspect(args))
  return got
end

describe("cli.run show", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("the call (1a)", function()
    it("spawns exactly show --json -- <ref> and gives the decoded JSON", function()
      H.serve({ stdout = SHOW })
      H.setup()
      local got = run({ "show", SHOW_ID })
      assert.is_nil(got.err)
      assert.is_nil(got.envelope)
      assert.equal(SHOW_ID, got.data.resource.id)
      assert.equal("notes", got.data.resource.title)
      assert.same({ H.show_line(SHOW_ID) }, H.argv_lines())
    end)

    it("calls on_done on the main loop, not in a fast event", function()
      H.serve({ stdout = SHOW })
      H.setup()
      local got = run({ "show", SHOW_ID })
      assert.is_false(got.fast)
    end)

    it("returns the process handle, which can be killed", function()
      H.serve({ stdout = SHOW, sleep = 0.3 })
      H.setup()
      local got = run({ "show", SHOW_ID })
      assert.is_not_nil(got.handle)
      assert.equal("function", type(got.handle.kill))
    end)

    it("puts a ref that looks like an option after the --", function()
      H.serve({ stdout = SHOW })
      H.setup()
      run({ "show", "-x" })
      run({ "show", "--help" })
      assert.same({ H.show_line("-x"), H.show_line("--help") }, H.argv_lines())
    end)

    it("passes a ref with spaces and shell metacharacters as one argument", function()
      H.serve({ stdout = SHOW })
      H.setup()
      local ref = "/tmp/a b;$(touch pwned) `touch pwned2` 'q' \"d\" *"
      run({ "show", ref })
      assert.same({ H.show_line(ref) }, H.argv_lines())
    end)

    it("puts a list cmd first, one argument each", function()
      H.serve({ stdout = SHOW })
      H.setup({ cmd = { H.fake, "--flag", "two words" } })
      run({ "show", SHOW_ID })
      assert.same({ "--flag\ttwo words\t" .. H.show_line(SHOW_ID) }, H.argv_lines())
    end)

    it("runs a string cmd as one program, never through a shell", function()
      local cwd = H.tmpdir()
      vim.api.nvim_set_current_dir(cwd)
      local fake = H.spaced_fake("sp ace;$(touch pwned) `touch pwned2`")
      H.serve({ stdout = SHOW })
      H.setup({ cmd = fake })
      run({ "show", SHOW_ID })
      assert.same({ H.show_line(SHOW_ID) }, H.argv_lines())
      assert.is_nil(vim.uv.fs_stat(cwd .. "/pwned"))
      assert.is_nil(vim.uv.fs_stat(cwd .. "/pwned2"))
    end)

    it("still runs find exactly as before", function()
      H.serve({ stdout = "cli_find__find_tag_json" })
      H.setup({ max_results = 7 })
      local got = run({ "find" })
      assert.is_nil(got.err)
      assert.equal(3, #got.data.results)
      assert.same({ "find\t--json\t--limit\t7" }, H.argv_lines())
    end)
  end)

  describe("refusals (1b)", function()
    local MALFORMED = {
      { "show" },
      { "show", "" },
      { "show", 5 },
      { "show", true },
      { "show", { "a" } },
      { "show", vim.NIL },
      { "show", "a", "b" },
      { "show", SHOW_ID, "--path-only" },
      { "show", "--json", SHOW_ID },
      { "find", "x" },
      { "find", "--limit", "5" },
      { "find", "--json" },
    }

    it(
      "spawns nothing for show without a usable ref or with extra arguments, and find with any",
      function()
        H.serve({ stdout = SHOW })
        H.setup()
        local cli = require("hali.cli")
        for _, args in ipairs(MALFORMED) do
          local done = 0
          local ok, handle = pcall(cli.run, args, function(err, data)
            done = done + 1
            assert(type(err) == "string" and err ~= "", "no message for " .. vim.inspect(args))
            assert(data == nil)
          end)
          assert.is_true(ok, "cli.run raised for " .. vim.inspect(args))
          assert.is_nil(handle, vim.inspect(args))
          assert.is_true(
            vim.wait(2000, function()
              return done == 1
            end, 20),
            "on_done was not called for " .. vim.inspect(args)
          )
        end
        H.settle(200)
        assert.same({}, H.argv_lines())
      end
    )

    it(
      "refuses every other subcommand, saying the plugin only runs describe, find and show",
      function()
        H.serve({ stdout = SHOW })
        H.setup()
        local cli = require("hali.cli")
        for _, sub in ipairs({
          "add",
          "new",
          "scan",
          "edit",
          "relate",
          "forget",
          "refresh",
          "relink",
          "query",
          "validate",
          "--dry-run",
          "--yes",
          "SHOW",
          "show ",
          "",
        }) do
          local got
          local handle = cli.run({ sub, "x" }, function(err, data)
            got = { err = err, data = data }
          end)
          assert.is_nil(handle, sub)
          assert.is_true(vim.wait(2000, function()
            return got ~= nil
          end, 20))
          assert.is_nil(got.data)
          assert.matches("find and show", got.err, 1, true)
        end
        H.settle(200)
        assert.same({}, H.argv_lines())
      end
    )
  end)

  describe("failures (1c)", function()
    it("gives the envelope's text and the envelope itself", function()
      H.serve({ stderr = "cli_resource__show_unknown_resource_json_envelope", exit = 1 })
      H.setup()
      local got = run({ "show", "/TMP/files/other.txt" })
      assert.is_nil(got.data)
      assert.matches("no cataloged Resource matches /TMP/files/other.txt", got.err, 1, true)
      assert.matches("Give the path of a cataloged file", got.err, 1, true)
      assert.equal("UNKNOWN_RESOURCE", got.envelope.error.rule)
      assert.equal("/TMP/files/other.txt", got.envelope.error.details.ref)
    end)

    it("gives the envelope of a find failure too, as the third argument", function()
      H.serve({ stderr = "cli_lock__store_locked_json_envelope", exit = 3 })
      H.setup()
      local got = run({ "find" })
      assert.is_nil(got.data)
      assert.matches("another hali process holds the store lock", got.err, 1, true)
      assert.equal("STORE_LOCKED", got.envelope.error.rule)
    end)

    it("gives no envelope when there was none", function()
      H.serve({ stderr_text = "boom: it broke\n", exit = 2 })
      H.setup()
      local got = run({ "show", SHOW_ID })
      assert.is_nil(got.data)
      assert.is_nil(got.envelope)
      assert.matches("show failed", got.err, 1, true)
      assert.matches("2", got.err, 1, true)
      assert.matches("boom: it broke", got.err, 1, true)
    end)

    it("reports a timeout as a show timeout", function()
      H.serve({ stdout = SHOW, sleep = 2 })
      H.setup()
      require("hali.cli").timeout_ms = 200
      local got = run({ "show", SHOW_ID })
      assert.is_nil(got.data)
      assert.matches("show timed out", got.err, 1, true)
    end)

    it("reports a program that does not exist", function()
      H.setup({ cmd = "/nonexistent/dir/hali" })
      local got = run({ "show", SHOW_ID })
      assert.is_nil(got.data)
      assert.matches("cannot run", got.err, 1, true)
      assert.matches("/nonexistent/dir/hali", got.err, 1, true)
    end)

    it("reports stdout that is not JSON", function()
      H.serve({ stdout_text = "this is { not json\n" })
      H.setup()
      local got = run({ "show", SHOW_ID })
      assert.is_nil(got.data)
      assert.matches("not a show result", got.err, 1, true)
    end)

    it("reports JSON without a resource, or with a resource that is not an object", function()
      for _, text in ipairs({
        '{"schema_version":1}\n',
        '{"schema_version":1,"resource":5}\n',
        '{"schema_version":1,"resource":null}\n',
        '{"schema_version":1,"results":[]}\n',
      }) do
        H.reset()
        H.serve({ stdout_text = text })
        H.setup()
        local got = run({ "show", SHOW_ID })
        assert.is_nil(got.data, text)
        assert.matches("not a show result", got.err, 1, true)
      end
    end)

    it("does not take a find result for a show result, nor the reverse", function()
      H.serve({ stdout = "cli_find__find_tag_json" })
      H.setup()
      local shown = run({ "show", SHOW_ID })
      assert.matches("not a show result", shown.err, 1, true)
      H.reset()
      H.serve({ stdout = SHOW })
      H.setup()
      local found = run({ "find" })
      assert.matches("not a find result", found.err, 1, true)
    end)
  end)
end)
