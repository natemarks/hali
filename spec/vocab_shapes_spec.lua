-- #31 goal map 14: a describe of a malformed shape is an ERROR notification, never a Lua error.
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

describe("malformed describe shapes", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("malformed shapes (14)", function()
    local BAD_NODES = {
      { "a string", { "x" } },
      { "a number", { 42 } },
      { "a null", { vim.NIL } },
    }

    --- Each way a list of Concepts (`key` "broader") or Types (`key` "parents") can be wrong.
    local function bad_lists(kind)
      local key = kind == "concept" and "broader" or "parents"
      local lists = vim.deepcopy(BAD_NODES)
      local function node(fields)
        return vim.tbl_extend(
          "force",
          { id = "n1", label = "n1", alt_labels = {}, [key] = {} },
          fields
        )
      end
      table.insert(lists, { "a node without an id", { node({ id = vim.NIL }) } })
      table.insert(lists, { key .. " as null", { node({ [key] = vim.NIL }) } })
      table.insert(lists, { key .. " as a string", { node({ [key] = "x" }) } })
      table.insert(lists, { key .. " as a number", { node({ [key] = 7 }) } })
      return lists
    end

    for _, kind in ipairs({ "concept", "type" }) do
      for _, case in ipairs(bad_lists(kind)) do
        local what, list = case[1], case[2]

        it("cli.run refuses a describe whose " .. kind .. "s hold " .. what, function()
          H.serve({ stdout_text = describe_of(kind, list) })
          local got = run({ "describe" })
          assert.equal(1, got.n)
          assert.equal(3, got.argc)
          assert.is_nil(got.data)
          assert.is_nil(got.envelope)
          assert.matches("not a describe result", got.err, 1, true)
        end)

        it(COMMANDS[kind] .. " shows an error for " .. what .. ", and no Lua error", function()
          H.serve({ stdout_text = describe_of(kind, list) })
          vim.cmd(COMMANDS[kind])
          assert.matches("not a describe result", H.wait_note(ERROR, 1500), 1, true)
          H.settle(200)
          assert.is_false(H.picker_open())
          assert.equal("", vim.v.errmsg)
        end)
      end
    end
  end)
end)
