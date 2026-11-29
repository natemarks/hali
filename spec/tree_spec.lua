-- #31 goal map 2a-2d: `hali.tree`, the pure tree of Concepts or Types.
--   tree.rows(nodes, parents_key) -> rows, truncated
--     `nodes` is describe's list (`concepts` with key "broader", `types` with key "parents").
--     A row is `{ node = <the node table>, depth = <0 for a root> }`.
--   tree.line(row, kind) -> text, highlights     (`kind` is "concept" or "type")
--     `highlights` is a list of `{ { first_byte, end_byte }, group }`, end exclusive, as in
--     `entry.parts`: `#id` is `Special` and `(id)` is `Comment`.
local H = require("spec.helpers")

local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local TYPES_DESCRIBE = "cli_type__describe_types_json"

--- `{ "id:depth", ... }` for rows.
local function shape(rows)
  local out = {}
  for _, row in ipairs(rows) do
    table.insert(out, row.node.id .. ":" .. row.depth)
  end
  return out
end

describe("hali.tree", function()
  local tree

  before_each(function()
    H.reset()
    H.unload()
    tree = require("hali.tree")
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("the Concept tree of the golden (2a)", function()
    it("puts each Concept under each of its broader Concepts, in describe's order", function()
      local rows, truncated = tree.rows(H.snap_json(TAGS_DESCRIBE).concepts, "broader")
      assert.is_false(truncated)
      assert.same({
        "animal:0",
        "bird:1",
        "mammal:1",
        "dog:2",
        "pet:0",
        "dog:1",
        "plant:0",
        "loop-a:0",
        "loop-b:1",
      }, shape(rows))
    end)

    it("keeps the node tables themselves, so a row gives back its Concept", function()
      local concepts = H.snap_json(TAGS_DESCRIBE).concepts
      local rows = tree.rows(concepts, "broader")
      assert.same(concepts[1], rows[1].node)
      assert.equal("dog", rows[4].node.id)
      assert.same({ "mammal", "pet" }, rows[4].node.broader)
    end)
  end)

  describe("the Type tree of the golden (2b)", function()
    it("follows parents", function()
      local rows, truncated = tree.rows(H.snap_json(TYPES_DESCRIBE).types, "parents")
      assert.is_false(truncated)
      assert.same({
        "Document:0",
        "Paper:1",
        "Draft:0",
        "Invoice:0",
        "Note:0",
        "Memo:1",
        "Receipt:0",
        "Ticket:0",
        "Loop1:0",
        "Loop2:1",
      }, shape(rows))
    end)
  end)

  describe("roots, empty lists, cycles and the cap (2c)", function()
    it("counts a Concept whose broader id is not in the list as a root", function()
      local rows = tree.rows({
        H.concept("a", "A", { "ghost" }),
        H.concept("b", "B", { "a" }),
      }, "broader")
      assert.same({ "a:0", "b:1" }, shape(rows))
    end)

    it("gives no rows for no nodes", function()
      local rows, truncated = tree.rows({}, "broader")
      assert.same({}, rows)
      assert.is_false(truncated)
    end)

    it("walks a Concept that is its own broader Concept once, after the real roots", function()
      local rows = tree.rows({ H.concept("s", "S", { "s" }), H.concept("t", "T", {}) }, "broader")
      assert.same({ "t:0", "s:0" }, shape(rows))
    end)

    it("walks a rootless cycle once, from its first Concept in describe's order", function()
      local rows = tree.rows({
        H.concept("c", "C", { "b" }),
        H.concept("a", "A", {}),
        H.concept("b", "B", { "c" }),
        H.concept("d", "D", { "b" }),
      }, "broader")
      assert.same({ "a:0", "c:0", "b:1", "d:2" }, shape(rows))
    end)

    it("shows a child under each parent with its whole subtree", function()
      local rows = tree.rows({
        H.concept("p", "P", {}),
        H.concept("q", "Q", {}),
        H.concept("m", "M", { "p", "q" }),
        H.concept("n", "N", { "m" }),
      }, "broader")
      assert.same({ "p:0", "m:1", "n:2", "q:0", "m:1", "n:2" }, shape(rows))
    end)

    it("stops at 10000 rows, however many paths a diamond chain has", function()
      -- Twenty levels of two Concepts, each broader than both of the next level: 2^20 paths.
      local nodes = { H.concept("top", "top", {}) }
      local above = { "top" }
      for level = 1, 20 do
        local here = { "l" .. level .. "a", "l" .. level .. "b" }
        for _, id in ipairs(here) do
          table.insert(nodes, H.concept(id, id, above))
        end
        above = here
      end
      local started = vim.uv.hrtime()
      local rows, truncated = tree.rows(nodes, "broader")
      local seconds = (vim.uv.hrtime() - started) / 1e9
      assert.equal(10000, #rows)
      assert.is_true(truncated)
      assert.is_true(seconds < 2, "the walk took " .. seconds .. " s")
    end)

    it("does not cut a list of exactly 10000 rows, and cuts 10001", function()
      local nodes = {}
      for i = 1, 10000 do
        table.insert(nodes, H.concept("n" .. i, "n" .. i, {}))
      end
      local rows, truncated = tree.rows(nodes, "broader")
      assert.equal(10000, #rows)
      assert.is_false(truncated)
      table.insert(nodes, H.concept("last", "last", {}))
      rows, truncated = tree.rows(nodes, "broader")
      assert.equal(10000, #rows)
      assert.is_true(truncated)
    end)
  end)

  describe("a row as text (2d)", function()
    local function line(node, depth, kind)
      return tree.line({ node = node, depth = depth }, kind)
    end

    it("indents two spaces per level and shows a label that is its id once", function()
      assert.equal("dog", (line(H.concept("dog", "dog"), 0, "concept")))
      assert.equal("    dog", (line(H.concept("dog", "dog"), 2, "concept")))
    end)

    it("adds #id to a Concept whose id differs from its label", function()
      local text, highlights = line(H.concept("loop-a", "loop a"), 0, "concept")
      assert.equal("loop a  #loop-a", text)
      assert.same({ { { 8, 15 }, "Special" } }, highlights)
      assert.equal("  loop a  #loop-a", (line(H.concept("loop-a", "loop a"), 1, "concept")))
    end)

    it("shows a Type as its label, and (id) when the id differs", function()
      assert.equal("  Paper", (line(H.type_node("Paper"), 1, "type")))
      local text, highlights = line(H.type_node("t-1", "Thing"), 0, "type")
      assert.equal("Thing  (t-1)", text)
      assert.same({ { { 7, 12 }, "Comment" } }, highlights)
    end)

    it("escapes a newline, an ESC and a bidi control, as spec 9.3 says", function()
      local text = line(H.concept("x", "a\nb\27c\u{202e}d"), 0, "concept")
      assert.equal("a\\u{a}b\\u{1b}c\\u{202e}d  #x", text)
      assert.is_nil(text:find("\n", 1, true))
      local escaped_id = line(H.concept("i\nd", "L"), 0, "concept")
      assert.equal("L  #i\\u{a}d", escaped_id)
      local type_text = line(H.type_node("t\27", "T\n"), 0, "type")
      assert.equal("T\\u{a}  (t\\u{1b})", type_text)
    end)

    it("cuts a label of 200 characters at 120, the last one an ellipsis", function()
      local text = line(H.concept("x", ("a"):rep(200)), 0, "concept")
      assert.equal(("a"):rep(119) .. "…  #x", text)
      local fits = line(H.concept("x", ("a"):rep(120)), 0, "concept")
      assert.equal(("a"):rep(120) .. "  #x", fits)
    end)

    it("cuts an id of 200 characters at 120 too", function()
      local text = line(H.concept(("b"):rep(200), "x"), 0, "concept")
      assert.equal("x  #" .. ("b"):rep(119) .. "…", text)
      local type_text = line(H.type_node(("b"):rep(200), "x"), 0, "type")
      assert.equal("x  (" .. ("b"):rep(119) .. "…)", type_text)
    end)

    it("never cuts inside a multibyte character", function()
      local text = line(H.concept("x", ("é"):rep(200)), 0, "concept")
      assert.equal(("é"):rep(119) .. "…  #x", text)
    end)

    it("keeps every highlight within the line", function()
      for _, row in ipairs({
        { H.concept(("b"):rep(200), ("a"):rep(200)), 3, "concept" },
        { H.concept("i\nd", "l\ne"), 1, "concept" },
        { H.type_node(("t"):rep(200), "T"), 2, "type" },
        { H.type_node("same"), 0, "type" },
      }) do
        local text, highlights = line(row[1], row[2], row[3])
        for _, highlight in ipairs(highlights) do
          assert.is_true(highlight[1][1] >= 0, vim.inspect(highlight))
          assert.is_true(highlight[1][1] < highlight[1][2], vim.inspect(highlight))
          assert.is_true(highlight[1][2] <= #text, vim.inspect(highlight) .. " in " .. text)
        end
      end
    end)
  end)
end)
