-- #31 goal map 4a-4b: `:Hali types`, the Type tree and the Resources of a Type.
local H = require("spec.helpers")

local TYPES_DESCRIBE = "cli_type__describe_types_json"
local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local FIND_TYPE = "cli_type__find_type_json"
local EMPTY_DESCRIBE = "cli_describe__describe_json_empty"
local EMPTY_FIND = "cli_find__find_json_empty"
local UNKNOWN = "cli_type__unknown_type_json_envelope"
local INFO, ERROR = vim.log.levels.INFO, vim.log.levels.ERROR

local DESCRIBE_LINE = "describe\t--json"
local DOCUMENT_LINE = H.find_line("--type=Document")

-- The types golden as the picker shows it (goal map 2b), top to bottom.
local TYPE_ROWS = {
  "Document",
  "  Paper",
  "Draft",
  "Invoice",
  "Note",
  "  Memo",
  "Receipt",
  "Ticket",
  "Loop1",
  "  Loop2",
}

describe(":Hali types", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("the tree and the Resources of a Type (4a)", function()
    it("spawns only describe and lists every Type under its parents", function()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker(10)
      assert.same(TYPE_ROWS, H.displays(picker))
      H.settle(200)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
    end)

    it("runs find --type=<id> and opens the Resources picker titled for the Type", function()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      H.route({ sub = "find", ref = "--type=Document", stdout = FIND_TYPE })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker(10)
      H.select_row(picker, "Document")
      H.press("<CR>")
      picker = H.wait_for_picker(2)
      assert.equal("Hali: Type Document", picker.prompt_title)
      assert.same({ "r1", "r2" }, H.picker_titles(picker))
      assert.same({ DESCRIBE_LINE, DOCUMENT_LINE }, H.argv_lines())
    end)

    it("treats <C-v>, <C-x> and <C-t> on a Type like <CR>", function()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      H.route({ sub = "find", ref = "--type=Document", stdout = FIND_TYPE })
      local expected = {}
      for _, key in ipairs({ "<C-v>", "<C-x>", "<C-t>" }) do
        H.reset_ui()
        vim.cmd("Hali types")
        local picker = H.wait_for_picker(10)
        H.select_row(picker, "Document")
        H.press(key)
        picker = H.wait_for_picker(2)
        assert.equal("Hali: Type Document", picker.prompt_title, key)
        assert.equal(1, #vim.api.nvim_list_tabpages(), key)
        vim.list_extend(expected, { DESCRIBE_LINE, DOCUMENT_LINE })
        assert.same(expected, H.argv_lines(), key)
      end
    end)

    it("shows (id) after a label that is not its id, and sends the id", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({}, {
          H.type_node("-t", "Dash type", {}),
          H.type_node("sub", "Sub", { "-t" }),
        }),
      })
      H.route({ sub = "find", ref = "--type=-t", stdout = FIND_TYPE })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker(2)
      assert.same({ "Dash type  (-t)", "  Sub  (sub)" }, H.displays(picker))
      H.select_row(picker, "Dash type  (-t)")
      H.press("<CR>")
      picker = H.wait_for_picker(2)
      assert.equal("Hali: Type Dash type", picker.prompt_title)
      assert.same({ DESCRIBE_LINE, H.find_line("--type=-t") }, H.argv_lines())
    end)

    it("lists the Types and not the Concepts", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      vim.cmd("Hali types")
      assert.equal("hali: no Types yet", H.wait_note(INFO, 3000))
      assert.is_false(H.picker_open())
    end)

    it("has no previewer for Types, even on a wide screen", function()
      H.wide()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker(10)
      assert.is_falsy(picker.previewer)
      H.select_row(picker, "  Paper")
      H.settle(200)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)
  end)

  describe("nothing to show and failures (4b)", function()
    it("says there are no Types yet, opens no picker and runs nothing more", function()
      H.serve({ stdout = EMPTY_DESCRIBE })
      vim.cmd("Hali types")
      assert.equal("hali: no Types yet", H.wait_note(INFO, 3000))
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)

    it("says no Resources have the Type when find is empty", function()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      H.route({ sub = "find", ref = "--type=Document", stdout = EMPTY_FIND })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker(10)
      H.select_row(picker, "Document")
      H.press("<CR>")
      assert.equal("hali: no Resources of Type Document or a subtype", H.wait_note(INFO, 3000))
      H.settle(200)
      assert.is_false(H.picker_open())
    end)

    it("shows an error envelope of find with the suggested command", function()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      H.route({ sub = "find", ref = "--type=Document", stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker(10)
      H.select_row(picker, "Document")
      H.press("<CR>")
      assert.matches(
        "Suggested command: hali --dry-run type add",
        H.wait_note(ERROR, 3000),
        1,
        true
      )
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.same({ DESCRIBE_LINE, DOCUMENT_LINE }, H.argv_lines())
    end)

    it("refuses a Type id with a NUL: a notification, and no find", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({}, { H.type_node("a\0b", "nul", {}) }),
      })
      vim.cmd("Hali types")
      local picker = H.wait_for_picker(1)
      assert.same({ "nul  (a\\u{0}b)" }, H.displays(picker))
      H.select_row(picker, "nul  (a\\u{0}b)")
      H.press("<CR>")
      assert.is_true(vim.wait(3000, function()
        return #H.notes > 0
      end, 20))
      H.settle(300)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)
  end)
end)
