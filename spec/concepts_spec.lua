-- #31 goal map 3a-3g: `:Hali concepts`, the Concept tree and the Resources of a Concept.
-- Seen through the real Telescope picker: `picker.manager:get_entry(i)` (its `value` is the
-- tree row, `:display()` its text), `picker.prompt_title`, `picker.previewer`.
local H = require("spec.helpers")

local TAGS = "cli_find__find_tag_json"
local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local TYPES_DESCRIBE = "cli_type__describe_types_json"
local EMPTY_DESCRIBE = "cli_describe__describe_json_empty"
local EMPTY_FIND = "cli_find__find_json_empty"
local TRUNCATED_FIND = "cli_find__find_json_truncated"
local UNKNOWN = "cli_tag__unknown_concept_json_envelope"
local LOCKED = "cli_lock__store_locked_json_envelope"
local CONCEPT_LIST = "cli_concept__concept_list_json"
local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

local DESCRIBE_LINE = "describe\t--json"
local MAMMAL_LINE = H.find_line("--tag=mammal")
local DOG_DOC = "0192f0c4-0000-7000-8000-000000000103"

-- The tags golden as the picker shows it (goal map 2a), top to bottom.
local TAGS_ROWS = {
  "animal",
  "  bird",
  "  mammal",
  "    dog",
  "pet",
  "  dog",
  "plant",
  "loop a  #loop-a",
  "  loop b  #loop-b",
}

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

--- `:Hali concepts` over a describe golden, with `find --tag=mammal` routed to the tags golden.
local function serve_tags()
  H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
  H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS })
end

describe(":Hali concepts", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("the tree (3a)", function()
    it("spawns only describe and lists every Concept under its broader Concepts", function()
      serve_tags()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(9)
      assert.same(TAGS_ROWS, H.displays(picker))
      H.settle(200)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
    end)

    it("gives each entry the tree row as its value", function()
      serve_tags()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(9)
      local value = picker.manager:get_entry(4).value
      assert.equal("dog", value.node.id)
      assert.equal(2, value.depth)
    end)

    it("lists the Concepts and none of the Types", function()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(1)
      assert.same({ "ml" }, H.displays(picker))
    end)
  end)

  describe("the fuzzy match (3b)", function()
    local function serve_list()
      local results = H.snap_json(CONCEPT_LIST).results
      H.route({ sub = "describe", stdout_text = H.describe(results) })
    end

    it("puts linked data under semantic web", function()
      serve_list()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(4)
      assert.same({
        "Zulu  #a-first",
        "machine learning  #ml",
        "semantic web  #semantic-web",
        "  linked data  #linked-data",
      }, H.displays(picker))
    end)

    it("matches an alt label", function()
      serve_list()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(4)
      picker:set_prompt("LD")
      picker = H.wait_for_picker(1)
      assert.same({ "  linked data  #linked-data" }, H.displays(picker))
    end)

    it("matches an alt label that shares nothing with the label or the id", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({
          H.concept("ml", "machine learning", {}, { "statistical-zzq" }),
          H.concept("web", "web", {}, {}),
        }),
      })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(2)
      picker:set_prompt("zzq")
      picker = H.wait_for_picker(1)
      assert.same({ "machine learning  #ml" }, H.displays(picker))
    end)

    it("matches the id", function()
      serve_list()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(4)
      picker:set_prompt("a-first")
      picker = H.wait_for_picker(1)
      assert.same({ "Zulu  #a-first" }, H.displays(picker))
    end)
  end)

  describe("a Concept's Resources (3c)", function()
    it("runs find --tag=<id> and opens the Resources picker titled for the Concept", function()
      serve_tags()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(9)
      H.select_row(picker, "  mammal")
      H.press("<CR>")
      picker = H.wait_for_picker(3)
      assert.equal("Hali: Concept mammal", picker.prompt_title)
      assert.same({ "dog doc", "dog plant doc", "mammal doc" }, H.picker_titles(picker))
      assert.same({ DESCRIBE_LINE, MAMMAL_LINE }, H.argv_lines())
      -- The Concept picker is gone: one picker is open.
      local prompts = 0
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "TelescopePrompt" then
          prompts = prompts + 1
        end
      end
      assert.equal(1, prompts)
    end)

    it("works from a Concept that appears twice, at either row", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=dog", stdout = TAGS })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(9)
      H.select_row(picker, "  dog")
      H.press("<CR>")
      picker = H.wait_for_picker(3)
      assert.equal("Hali: Concept dog", picker.prompt_title)
      assert.same({ DESCRIBE_LINE, H.find_line("--tag=dog") }, H.argv_lines())
    end)

    it(
      "gives the Resources entries their usual actions: a Missing one only the relink notice",
      function()
        serve_tags()
        vim.cmd("Hali concepts")
        local picker = H.wait_for_picker(9)
        H.select_row(picker, "  mammal")
        H.press("<CR>")
        picker = H.wait_for_picker(3)
        H.select(picker, DOG_DOC)
        H.press("<CR>")
        assert.matches("hali relink", H.wait_note(WARN, 3000), 1, true)
        assert.same({}, H.buffers_named("/fixtures/tags/dog.txt"))
        assert.same({}, H.ui_open_calls())
      end
    )

    it("sends a Concept id that starts with a dash as one --tag= token", function()
      local record = H.record({ title = "dashed", path = "/TMP/files/dashed.txt" })
      H.route({
        sub = "describe",
        stdout_text = H.describe({ H.concept("-x", "dash x", {}) }),
      })
      H.route({ sub = "find", ref = "--tag=-x", stdout_text = find_text({ record }) })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(1)
      assert.same({ "dash x  #-x" }, H.displays(picker))
      H.select_row(picker, "dash x  #-x")
      H.press("<CR>")
      picker = H.wait_for_picker(1)
      assert.equal("Hali: Concept dash x", picker.prompt_title)
      assert.same({ "dashed" }, H.picker_titles(picker))
      assert.same({ DESCRIBE_LINE, H.find_line("--tag=-x") }, H.argv_lines())
    end)

    it("treats <C-v>, <C-x> and <C-t> on a Concept like <CR>", function()
      serve_tags()
      local expected = {}
      for _, key in ipairs({ "<C-v>", "<C-x>", "<C-t>" }) do
        H.reset_ui()
        vim.cmd("Hali concepts")
        local picker = H.wait_for_picker(9)
        H.select_row(picker, "  mammal")
        H.press(key)
        picker = H.wait_for_picker(3)
        assert.equal("Hali: Concept mammal", picker.prompt_title, key)
        assert.equal(1, #vim.api.nvim_list_tabpages(), key)
        vim.list_extend(expected, { DESCRIBE_LINE, MAMMAL_LINE })
        assert.same(expected, H.argv_lines(), key)
      end
    end)
  end)

  describe("nothing to show (3d)", function()
    it("says there are no Concepts yet, opens no picker and runs nothing more", function()
      H.serve({ stdout = EMPTY_DESCRIBE })
      vim.cmd("Hali concepts")
      assert.equal("hali: no Concepts yet", H.wait_note(INFO, 3000))
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
    end)

    it("says so for a store that has Types but no Concepts", function()
      H.route({ sub = "describe", stdout_text = H.describe({}, { H.type_node("Note") }) })
      vim.cmd("Hali concepts")
      assert.equal("hali: no Concepts yet", H.wait_note(INFO, 3000))
      H.settle(200)
      assert.is_false(H.picker_open())
    end)
  end)

  describe("what the CLI answers to find and describe (3e)", function()
    local function open_mammal()
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(9)
      H.select_row(picker, "  mammal")
      H.press("<CR>")
    end

    it("says no Resources are tagged when find is empty", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stdout = EMPTY_FIND })
      open_mammal()
      assert.equal(
        "hali: no Resources tagged mammal or a narrower Concept",
        H.wait_note(INFO, 3000)
      )
      H.settle(200)
      assert.is_false(H.picker_open())
    end)

    it("warns when find is truncated, and still opens the picker", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stdout = TRUNCATED_FIND })
      open_mammal()
      assert.matches("showing", H.wait_note(WARN, 3000), 1, true)
      local picker = H.wait_for_picker()
      assert.equal("Hali: Concept mammal", picker.prompt_title)
    end)

    it("shows an error envelope of find with the suggested command, never running it", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stderr = UNKNOWN, exit = 1 })
      open_mammal()
      local shown = H.wait_note(ERROR, 3000)
      assert.matches("Suggested command: hali --dry-run concept add", shown, 1, true)
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.same({ DESCRIBE_LINE, MAMMAL_LINE }, H.argv_lines())
    end)

    it("shows an error when describe fails, with no picker", function()
      H.route({ sub = "describe", stderr = LOCKED, exit = 3 })
      vim.cmd("Hali concepts")
      assert.matches("store lock", H.wait_note(ERROR, 3000), 1, true)
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)

    it("shows an error when describe prints something else", function()
      H.route({ sub = "describe", stdout_text = '{"schema_version":1}\n' })
      vim.cmd("Hali concepts")
      assert.matches("not a describe result", H.wait_note(ERROR, 3000), 1, true)
      assert.is_false(H.picker_open())
    end)
  end)

  describe("previews (3f)", function()
    it("has no previewer for Concepts, and one for the Resources", function()
      H.wide()
      serve_tags()
      H.route({ sub = "show", stdout = "cli_resource__show_json" })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(9)
      assert.is_falsy(picker.previewer)
      assert.is_nil(H.preview_buf(picker))
      H.select_row(picker, "  mammal")
      H.settle(200)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
      H.press("<CR>")
      picker = H.wait_for_picker(3)
      assert.is_truthy(picker.previewer)
      H.select(picker, DOG_DOC)
      H.wait_preview(picker, "dog doc")
    end)
  end)

  describe("hostile text (3g)", function()
    it("shows a label and an id escaped, never with a raw control character", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({ H.concept("a\nb\27c", "lab\ne\27l\u{202e}x", {}) }),
      })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(1)
      local text = H.displays(picker)[1]
      assert.equal("lab\\u{a}e\\u{1b}l\\u{202e}x  #a\\u{a}b\\u{1b}c", text)
      assert.is_nil(text:find("[%c]"))
    end)

    it("refuses a Concept id with a NUL: a notification, and no find", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({ H.concept("a\0b", "nul", {}) }),
      })
      vim.cmd("Hali concepts")
      local picker = H.wait_for_picker(1)
      assert.same({ "nul  #a\\u{0}b" }, H.displays(picker))
      H.select_row(picker, "nul  #a\\u{0}b")
      H.press("<CR>")
      assert.is_true(vim.wait(3000, function()
        return #H.notes > 0
      end, 20))
      H.settle(300)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)
  end)
end)
