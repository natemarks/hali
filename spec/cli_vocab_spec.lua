-- #31 goal map 1a-1d: `cli.run` runs `describe`, and `find` with one Concept or Type, refuses
-- everything else before spawning, and validates a describe result. Seen through
-- `require("hali.cli").run` and the fake `hali`'s argv log.
local H = require("spec.helpers")

local TAGS = "cli_find__find_tag_json"
local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local DESCRIBE_LINE = "describe\t--json"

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

describe("cli.run describe and find with a Concept or a Type", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("describe (1a)", function()
    it("spawns exactly describe --json and gives the decoded golden", function()
      H.serve({ stdout = TAGS_DESCRIBE })
      H.setup()
      local got = run({ "describe" })
      assert.is_nil(got.err)
      assert.is_nil(got.envelope)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
      assert.same(H.snap_json(TAGS_DESCRIBE).concepts, got.data.concepts)
      assert.same({}, got.data.types)
      assert.equal(4, #got.data.relation_kinds)
      assert.is_false(got.fast)
    end)

    it("puts a list cmd first, one argument each", function()
      H.serve({ stdout = TAGS_DESCRIBE })
      H.setup({ cmd = { H.fake } })
      local got = run({ "describe" })
      assert.is_nil(got.err)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)

    it("takes no limit: max_results does not reach describe", function()
      H.serve({ stdout = TAGS_DESCRIBE })
      H.setup({ max_results = 7 })
      run({ "describe" })
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)
  end)

  describe("find with a Concept or a Type (1b)", function()
    it("sends the Concept id as one --tag= token after the limit", function()
      H.serve({ stdout = TAGS })
      H.setup()
      local got = run({ "find", tag = "mammal" })
      assert.is_nil(got.err)
      assert.equal(3, #got.data.results)
      assert.same({ H.find_line("--tag=mammal") }, H.argv_lines())
    end)

    it("sends the Type id as one --type= token after the limit", function()
      H.serve({ stdout = TAGS })
      H.setup()
      run({ "find", type = "Document" })
      assert.same({ H.find_line("--type=Document") }, H.argv_lines())
    end)

    it("joins an id that starts with a dash to the flag, so it is never read as a flag", function()
      H.serve({ stdout = TAGS })
      H.setup()
      run({ "find", tag = "-x" })
      run({ "find", type = "--help" })
      assert.same({ H.find_line("--tag=-x"), H.find_line("--type=--help") }, H.argv_lines())
    end)

    it("passes an id with =, spaces and shell metacharacters as one argument", function()
      H.serve({ stdout = TAGS })
      H.setup()
      local ids = { "a=b", "has space", "$(touch pwned) `x` 'q' \"d\" *;|&", "ü" }
      local expected = {}
      for _, id in ipairs(ids) do
        run({ "find", tag = id })
        table.insert(expected, H.find_line("--tag=" .. id))
      end
      assert.same(expected, H.argv_lines())
    end)

    it("takes the limit from max_results, before the token", function()
      H.serve({ stdout = TAGS })
      H.setup({ max_results = 7 })
      run({ "find", tag = "mammal" })
      run({ "find" })
      assert.same(
        { "find\t--json\t--limit\t7\t--tag=mammal", "find\t--json\t--limit\t7" },
        H.argv_lines()
      )
    end)

    it("still runs a plain find", function()
      H.serve({ stdout = TAGS })
      H.setup()
      local got = run({ "find" })
      assert.is_nil(got.err)
      assert.same({ H.FIND_LINE }, H.argv_lines())
    end)
  end)

  describe("refusals (1c)", function()
    local NUL = "a\0b"
    local MALFORMED = {
      { "describe", "x" },
      { "describe", "--json" },
      { "describe", tag = "x" },
      { "describe", exact = true },
      { "find", tag = "a", type = "b" },
      { "find", tag = "" },
      { "find", type = "" },
      { "find", tag = 5 },
      { "find", type = 5 },
      { "find", tag = true },
      { "find", tag = { "a" } },
      { "find", tag = vim.NIL },
      { "find", tag = NUL },
      { "find", type = NUL },
      { "find", "--tag", "x" },
      { "find", "--tag=x" },
      { "find", "x", tag = "y" },
      { "find", exact = true },
      { "find", tag = "a", exact = true },
      { "find", via = "x" },
      { "find", tag = "a", via = "x" },
      { "find", related_to = "x" },
      { "find", tag = "a", related_to = "0192f0c4-0000-7000-8000-000000000102" },
      { "find", tag = "a", limit = 5 },
      { "show", "x", tag = "y" },
    }

    it("spawns nothing for any of them and says why", function()
      H.serve({ stdout = TAGS })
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
    end)

    it("names describe, find and show when the subcommand is unknown", function()
      H.serve({ stdout = TAGS })
      H.setup()
      for _, sub in ipairs({ "add", "relate", "query", "concept", "validate", "DESCRIBE", "" }) do
        local got = run({ sub, "x" })
        assert.is_nil(got.handle, sub)
        assert.is_nil(got.data)
        assert.matches("describe, find and show", got.err, 1, true)
      end
      H.settle(200)
      assert.same({}, H.argv_lines())
    end)
  end)

  describe("the result (1d)", function()
    it("refuses a JSON object that is not a describe result", function()
      H.serve({ stdout_text = '{"schema_version":1}\n' })
      H.setup()
      local got = run({ "describe" })
      assert.is_nil(got.data)
      assert.matches("not a describe result", got.err, 1, true)
    end)

    it("refuses a describe result without its concepts, types or relation_kinds", function()
      H.setup()
      for _, text in ipairs({
        '{"schema_version":1,"types":[],"relation_kinds":[]}',
        '{"schema_version":1,"concepts":[],"relation_kinds":[]}',
        '{"schema_version":1,"concepts":[],"types":[]}',
        '{"schema_version":1,"concepts":"x","types":[],"relation_kinds":[]}',
        "[]",
        "not json",
      }) do
        H.serve({ stdout_text = text .. "\n" })
        local got = run({ "describe" })
        assert.is_nil(got.data, text)
        assert.matches("not a describe result", got.err, 1, true)
      end
    end)

    it("accepts a describe result with a key it does not know (a skill key, #28)", function()
      local describe = H.snap_json(TAGS_DESCRIBE)
      describe.skill = { name = "hali", installed = false }
      describe.future = { 1, 2, 3 }
      H.serve({ stdout_text = vim.json.encode(describe) .. "\n" })
      H.setup()
      local got = run({ "describe" })
      assert.is_nil(got.err)
      assert.equal(8, #got.data.concepts)
    end)

    it("gives the text and the envelope of a failed describe", function()
      H.serve({ stderr = "cli_lock__store_locked_json_envelope", exit = 3 })
      H.setup()
      local got = run({ "describe" })
      assert.is_nil(got.data)
      assert.matches("another hali process holds the store lock", got.err, 1, true)
      assert.equal("STORE_LOCKED", got.envelope.error.rule)
    end)

    it("gives the envelope of a failed find with a Concept", function()
      H.serve({ stderr = "cli_tag__unknown_concept_json_envelope", exit = 1 })
      H.setup()
      local got = run({ "find", tag = "machin learning" })
      assert.is_nil(got.data)
      assert.matches("Suggested command: hali --dry-run concept add", got.err, 1, true)
      assert.equal("UNKNOWN_CONCEPT", got.envelope.error.rule)
    end)

    it("refuses find output that is not a find result", function()
      H.serve({ stdout_text = '{"schema_version":1}\n' })
      H.setup()
      local got = run({ "find", type = "Document" })
      assert.is_nil(got.data)
      assert.matches("not a find result", got.err, 1, true)
    end)
  end)
end)
