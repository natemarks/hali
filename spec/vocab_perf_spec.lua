-- #31 goal map 16: a diamond-heavy hierarchy with huge labels, and a 5 MB label, open fast.
local H = require("spec.helpers")

local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local TYPES_DESCRIBE = "cli_type__describe_types_json"
local TAGS = "cli_find__find_tag_json"
local TYPE_FIND = "cli_type__find_type_json"
local EMPTY_FIND = "cli_find__find_json_empty"
local RELATIONS = "cli_relation__show_relations_json"
local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

local DESCRIBE_LINE = "describe\t--json"

--- A find answer around these records.
local function find_text(records)
  return vim.json.encode({
    schema_version = 1,
    results = records,
    total = #records,
    truncated = false,
    next_offset = vim.NIL,
  }) .. "\n"
end

--- Run `cli.run(args)` and wait for `on_done`: `{ n, argc, err, data, envelope }`.
local function run(args)
  local got = { n = 0 }
  require("hali.cli").run(args, function(...)
    got.n = got.n + 1
    got.argc = select("#", ...)
    got.err, got.data, got.envelope = ...
  end)
  local ok = vim.wait(5000, function()
    return got.n > 0
  end, 20)
  assert(ok, "on_done was never called for " .. vim.inspect(args))
  return got
end

--- The number of characters of a string.
local function chars(s)
  return vim.fn.strchars(s)
end

--- `count` Concepts with no broader Concept, or `count` Types with no parent.
local function roots(kind, count)
  local nodes = {}
  for i = 1, count do
    local id = "n" .. i
    nodes[i] = kind == "concept" and H.concept(id, id, {}) or H.type_node(id, id, {})
  end
  return nodes
end

--- The describe answer for a list of Concepts or of Types.
local function describe_of(kind, nodes)
  if kind == "concept" then
    return H.describe(nodes, {})
  end
  return H.describe({}, nodes)
end

local COMMANDS = { concept = "Hali concepts", type = "Hali types" }

describe("the Concept picker over huge labels", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  -- ---- 16 ----------------------------------------------------------------------------------

  describe("a diamond hierarchy with huge labels (16)", function()
    --- 32 Concepts in 16 layers of two; each is broader-ed by both Concepts of the layer above,
    --- and its label and alt label are 10 KB plus one right-to-left override.
    local function diamonds()
      local nodes = {}
      for layer = 0, 15 do
        for _, side in ipairs({ "a", "b" }) do
          local id = string.format("l%02d%s", layer, side)
          local broader = {}
          if layer > 0 then
            broader = {
              string.format("l%02da", layer - 1),
              string.format("l%02db", layer - 1),
            }
          end
          local junk = ("x"):rep(10240) .. "\u{202e}"
          table.insert(nodes, H.concept(id, id .. junk, broader, { id .. "alt" .. junk }))
        end
      end
      return nodes
    end

    it("opens the picker in under 2 s, with every row's ordinal capped", function()
      H.route({ sub = "describe", stdout_text = H.describe(diamonds(), {}) })
      local started = vim.uv.hrtime()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(10000, 15000)
      local elapsed_ms = (vim.uv.hrtime() - started) / 1e6
      assert.is_true(elapsed_ms < 2000, string.format("took %.0f ms", elapsed_ms))
      assert.equal(10000, picker.manager:num_results())
      local ordinal = picker.manager:get_entry(1).ordinal
      assert.is_true(#ordinal <= 2000, "the ordinal is " .. #ordinal .. " bytes")
    end)

    it("opens the picker in under 1 s over a 5 MB label and a 5 MB alt label", function()
      -- 5 MB of characters that all need escaping: sanitising it whole is slow and 6 times larger.
      local label = ("\u{202e}"):rep(math.floor(5 * 1024 * 1024 / 3))
      H.route({
        sub = "describe",
        stdout_text = H.describe({ H.concept("big", label, {}, { label }) }, {}),
      })
      local started = vim.uv.hrtime()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(1, 15000)
      -- The row is drawn too: its entry is made and its line built.
      local ordinal = picker.manager:get_entry(1).ordinal
      local line = H.displays(picker)[1]
      local elapsed_ms = (vim.uv.hrtime() - started) / 1e6
      assert.is_true(elapsed_ms < 1000, string.format("took %.0f ms", elapsed_ms))
      assert.is_true(#ordinal <= 2000, "the ordinal is " .. #ordinal .. " bytes")
      assert.is_true(#line < 1000, "the line is " .. #line .. " bytes")
    end)
  end)
end)
