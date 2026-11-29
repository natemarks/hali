-- #31 goal map 12, 13, 15, 17, 18, 19: what the review of the Concept, Type and related pickers
-- found: the cut warning, a hostile label in a title, a deep chain, a late find answer, no
-- Telescope, an empty selection and a repeated parent.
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

describe("the Concept, Type and related pickers, hardened", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  -- ---- 12 ----------------------------------------------------------------------------------

  describe("the tree cut at 10000 rows (12)", function()
    for _, kind in ipairs({ "concept", "type" }) do
      local Kind = kind == "concept" and "Concept" or "Type"

      it("warns for a " .. kind .. " tree of 10001 roots and shows exactly 10000", function()
        H.route({ sub = "describe", stdout_text = describe_of(kind, roots(kind, 10001)) })
        vim.cmd(COMMANDS[kind])
        local picker = H.wait_for_picker(10000, 30000)
        assert.equal(10000, picker.manager:num_results())
        assert.matches("the " .. Kind .. " tree is cut at 10000 rows", H.notes_text(WARN), 1, true)
        assert.equal("", H.notes_text(ERROR))
      end)

      it("does not warn for a " .. kind .. " tree of exactly 10000 roots", function()
        H.route({ sub = "describe", stdout_text = describe_of(kind, roots(kind, 10000)) })
        vim.cmd(COMMANDS[kind])
        local picker = H.wait_for_picker(10000, 30000)
        assert.equal(10000, picker.manager:num_results())
        H.settle(200)
        assert.equal("", H.notes_text(WARN))
      end)
    end
  end)

  -- ---- 13 ----------------------------------------------------------------------------------

  describe("a hostile label in a title and a message (13)", function()
    local LABEL = "a\nb\u{202e}" .. ("x"):rep(200)
    local ESCAPED_START = "a\\u{a}b\\u{202e}"

    --- Open the tree of one node labelled LABEL and press <CR> on it.
    local function choose(kind, flag_ref, find_route)
      local node = kind == "concept" and H.concept("c1", LABEL, {}) or H.type_node("c1", LABEL, {})
      H.route({ sub = "describe", stdout_text = describe_of(kind, { node }) })
      H.route(vim.tbl_extend("force", { sub = "find", ref = flag_ref }, find_route))
      vim.cmd(COMMANDS[kind])
      local picker = H.wait_for_picker(1)
      H.select_row(picker, H.displays(picker)[1])
      H.press("<CR>")
    end

    for _, kind in ipairs({ "concept", "type" }) do
      local Kind = kind == "concept" and "Concept" or "Type"
      local flag = kind == "concept" and "--tag=c1" or "--type=c1"

      it("keeps the title of a " .. kind .. "'s Resources safe and short", function()
        choose(kind, flag, { stdout_text = find_text({ H.record({ title = "one" }) }) })
        local picker = H.wait_for_picker(1)
        local title = picker.prompt_title
        assert.matches("^Hali: " .. Kind .. " " .. ESCAPED_START, title)
        assert.is_nil(title:find("%c"), vim.inspect(title))
        assert.is_nil(title:find("\u{202e}", 1, true), vim.inspect(title))
        assert.is_true(chars(title) <= 60, chars(title) .. " characters: " .. title)
      end)

      it("keeps the empty message of a " .. kind .. " safe and the label short", function()
        choose(kind, flag, { stdout = EMPTY_FIND })
        local message = H.wait_note(INFO, 3000)
        local prefix = kind == "concept" and "hali: no Resources tagged "
          or "hali: no Resources of Type "
        local suffix = kind == "concept" and " or a narrower Concept" or " or a subtype"
        assert.equal(prefix, message:sub(1, #prefix))
        assert.equal(suffix, message:sub(-#suffix))
        local label = message:sub(#prefix + 1, #message - #suffix)
        assert.is_nil(message:find("%c"), vim.inspect(message))
        assert.is_nil(message:find("\u{202e}", 1, true), vim.inspect(message))
        assert.equal(ESCAPED_START, label:sub(1, #ESCAPED_START))
        assert.is_true(chars(label) <= 120, chars(label) .. " characters in the label")
      end)
    end
  end)

  -- ---- 15 ----------------------------------------------------------------------------------

  describe("tree.rows on a deep chain (15)", function()
    --- `count` Concepts, each broader than the next: n1 is the root.
    local function chain(count)
      local nodes = {}
      for i = 1, count do
        nodes[i] = H.concept("n" .. i, "n" .. i, i > 1 and { "n" .. (i - 1) } or {})
      end
      return nodes
    end

    before_each(function()
      H.unload()
    end)

    it("cuts a chain of 12000 Concepts at 10000 rows without an error", function()
      local tree = require("hali.tree")
      local ok, rows, truncated = pcall(tree.rows, chain(12000), "broader")
      assert.is_true(ok, tostring(rows))
      assert.equal(10000, #rows)
      assert.is_true(truncated)
      assert.equal("n1", rows[1].node.id)
      assert.equal(0, rows[1].depth)
      assert.equal("n10000", rows[10000].node.id)
      assert.equal(9999, rows[10000].depth)
    end)

    it("returns all 9000 rows of a chain of 9000 Concepts", function()
      local tree = require("hali.tree")
      local ok, rows, truncated = pcall(tree.rows, chain(9000), "broader")
      assert.is_true(ok, tostring(rows))
      assert.equal(9000, #rows)
      assert.is_false(truncated)
      assert.equal(8999, rows[9000].depth)
    end)
  end)

  -- ---- 17 ----------------------------------------------------------------------------------

  describe("a late find answer (17)", function()
    local CASES = {
      concept = {
        describe = TAGS_DESCRIBE,
        ref = "--tag=mammal",
        find = TAGS,
        row = "  mammal",
        count = 9,
        results = 3,
      },
      type = {
        describe = TYPES_DESCRIBE,
        ref = "--type=Document",
        find = TYPE_FIND,
        row = "Document",
        count = 10,
        results = 2,
      },
    }

    --- Open the tree, choose the row, and leave `find` sleeping for half a second.
    local function choose(kind)
      local case = CASES[kind]
      H.route({ sub = "describe", stdout = case.describe })
      H.route({ sub = "find", ref = case.ref, stdout = case.find, sleep = 0.5 })
      vim.cmd(COMMANDS[kind])
      local picker = H.wait_for_picker(case.count)
      H.select_row(picker, case.row)
      H.press("<CR>")
      assert.is_true(vim.wait(3000, function()
        return not H.picker_open()
      end, 20))
    end

    for _, kind in ipairs({ "concept", "type" }) do
      for _, move in ipairs({ "enew", "tabnew" }) do
        it("opens no " .. kind .. " Resources picker after :" .. move, function()
          choose(kind)
          vim.cmd(move)
          local where = vim.api.nvim_get_current_buf()
          local tab = vim.api.nvim_get_current_tabpage()
          assert.is_true(vim.wait(5000, function()
            return #H.done_lines() > 0
          end, 20))
          H.settle(400)
          assert.is_false(H.picker_open())
          assert.equal(where, vim.api.nvim_get_current_buf())
          assert.equal(tab, vim.api.nvim_get_current_tabpage())
          assert.equal("", H.notes_text(ERROR))
        end)
      end

      it("still opens the " .. kind .. " Resources picker when the user stays", function()
        choose(kind)
        local picker = H.wait_for_picker(CASES[kind].results, 5000)
        assert.is_truthy(
          picker.prompt_title:match("^Hali: " .. (kind == "concept" and "Concept" or "Type"))
        )
      end)
    end
  end)

  -- ---- 18 ----------------------------------------------------------------------------------

  describe("without Telescope (18)", function()
    -- #32: the pickers fall back to vim.ui.select, so the data is spawned and a menu is shown.
    local sel

    before_each(function()
      sel = H.capture_select()
    end)

    for _, case in ipairs({
      { command = "Hali concepts", prompt = "Hali: Concepts", kind = "hali.concept" },
      { command = "Hali types", prompt = "Hali: Types", kind = "hali.type" },
    }) do
      it(":" .. case.command .. " shows a vim.ui.select menu and spawns only describe", function()
        H.route({
          sub = "describe",
          stdout_text = H.describe({ H.concept("c", "c", {}) }, { H.type_node("T", "T", {}) }),
        })
        H.without_telescope(function()
          vim.cmd(case.command)
          local call = sel.wait(1)
          assert.equal(case.prompt, call.opts.prompt)
          assert.equal(case.kind, call.opts.kind)
          assert.equal(1, #call.items)
          H.settle(300)
        end)
        assert.same({ DESCRIBE_LINE }, H.argv_lines())
        assert.equal("", H.notes_text(ERROR))
        assert.equal("", vim.v.errmsg)
      end)
    end

    it(":Hali related shows a vim.ui.select menu and spawns only show", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      H.without_telescope(function()
        vim.cmd("Hali related")
        local call = sel.wait(1)
        assert.equal("Hali: related to r1", call.opts.prompt)
        assert.equal("hali.resource", call.opts.kind)
        assert.equal(4, #call.items)
        H.settle(300)
      end)
      assert.same({ H.show_line(path) }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
      assert.equal("", vim.v.errmsg)
    end)
  end)

  -- ---- 19 ----------------------------------------------------------------------------------

  describe("an empty selection and a repeated parent (19)", function()
    it("does nothing when <CR> is pressed with no entry, and keeps the picker open", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(9)
      picker:set_prompt("zzzzqqqq")
      picker = H.wait_for_picker(0)
      H.press("<CR>")
      H.settle(300)
      assert.is_true(H.picker_open())
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
      assert.equal("", H.notes_text(WARN))
    end)

    it("shows a Concept once under a parent that lists it twice", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({
          H.concept("a", "a", {}),
          H.concept("b", "b", { "a", "a" }),
        }),
      })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker()
      H.settle(300)
      assert.same({ "a", "  b" }, H.displays(picker))
    end)

    it("shows a Type once under a parent that lists it twice", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({}, {
          H.type_node("A", "A", {}),
          H.type_node("B", "B", { "A", "A" }),
        }),
      })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker()
      H.settle(300)
      assert.same({ "A", "  B" }, H.displays(picker))
    end)

    it("tree.rows lists a repeated parent once", function()
      H.unload()
      local rows = require("hali.tree").rows({
        H.concept("a", "a", {}),
        H.concept("b", "b", { "a", "a" }),
      }, "broader")
      assert.equal(2, #rows)
    end)
  end)
end)
