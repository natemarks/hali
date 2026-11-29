-- #31 goal map 14: a show whose relations are malformed is an ERROR, never a Lua error.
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

describe("malformed show shapes", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("show (14)", function()
    -- A show whose relations are not the shape `:Hali related` reads.
    local RESOURCE = H.record({ title = "r1", path = "/TMP/files/r1.txt" })
    local OTHER = H.record({ id = "0192f0c4-0000-7000-8000-0000000000bb", title = "other" })
    local function relation(resource)
      return { direction = "out", relation = "dcterms:isPartOf", resource = resource }
    end
    local BAD_RELATIONS = {
      { "a string", { "x" } },
      { "a number", { 42 } },
      { "a null", { vim.NIL } },
      { "an item without a resource", { { direction = "out", relation = "dcterms:isPartOf" } } },
      { "an item whose resource is a string", { relation("x") } },
      { "an item whose resource has no path", { relation({ title = "t" }) } },
      { "an item whose resource has no title", { relation({ path = "/TMP/x" }) } },
      {
        "a good item then a bad one",
        { relation(OTHER), relation({ title = "t" }) },
      },
    }

    for _, case in ipairs(BAD_RELATIONS) do
      local what, relations = case[1], case[2]

      it("cli.run refuses a show whose relations hold " .. what, function()
        H.serve({
          stdout_text = vim.json.encode({
            schema_version = 1,
            resource = H.show_resource(RESOURCE, { relations = relations }),
          }) .. "\n",
        })
        local got = run({ "show", "/TMP/files/r1.txt" })
        assert.equal(1, got.n)
        assert.equal(3, got.argc)
        assert.is_nil(got.data)
        assert.is_nil(got.envelope)
        assert.matches("not a show result", got.err, 1, true)
      end)

      it(":Hali related shows an error for " .. what .. ", and no Lua error", function()
        local path = H.edit(H.tmpdir() .. "/r1.txt")
        H.route({
          sub = "show",
          ref = path,
          resource = H.show_resource(RESOURCE, { relations = relations }),
        })
        vim.cmd("Hali related")
        assert.matches("not a show result", H.wait_note(ERROR, 1500), 1, true)
        H.settle(200)
        assert.is_false(H.picker_open())
        assert.equal("", vim.v.errmsg)
      end)
    end

    it("cli.run still accepts the golden show with four relations", function()
      H.serve({ stdout = RELATIONS })
      local got = run({ "show", "/TMP/files/r1.txt" })
      assert.is_nil(got.err)
      assert.equal(4, #got.data.resource.relations)
    end)

    it("cli.run still accepts the golden describes", function()
      for _, name in ipairs({ TAGS_DESCRIBE, TYPES_DESCRIBE }) do
        H.serve({ stdout = name })
        local got = run({ "describe" })
        assert.is_nil(got.err, name)
        assert.is_table(got.data, name)
      end
    end)
  end)
end)
