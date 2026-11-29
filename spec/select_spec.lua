-- #32 goal map 3a-3g: without Telescope, every picker runs through `vim.ui.select` (no preview).
-- Seen through `H.capture_select()`: each call's items, `opts.prompt`, `opts.kind` and
-- `format_item(item)` text, and the answer the spec gives (`choose` or `cancel`).
local H = require("spec.helpers")

local TAGS = "cli_find__find_tag_json"
local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local TYPES_DESCRIBE = "cli_type__describe_types_json"
local TYPE_FIND = "cli_type__find_type_json"
local OPEN_CONFIG = "cli_open__find_open_config_json"
local EMPTY_DESCRIBE = "cli_describe__describe_json_empty"
local EMPTY_FIND = "cli_find__find_json_empty"
local TRUNCATED_FIND = "cli_find__find_json_truncated"
local UNKNOWN = "cli_tag__unknown_concept_json_envelope"
local LOCKED = "cli_lock__store_locked_json_envelope"
local RELATIONS = "cli_relation__show_relations_json"
local SHOW = "cli_resource__show_json"
local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

local DESCRIBE_LINE = "describe\t--json"
local MAMMAL_LINE = H.find_line("--tag=mammal")
local DOCUMENT_LINE = H.find_line("--type=Document")

local ACTIONS = {
  "open",
  "open in a vertical split",
  "open in a split",
  "open in a tab",
  "open with the system opener",
  "yank the path",
}

-- The Resource lines of the tags golden, as the fallback shows them.
local TAG_LINES = {
  "mammal doc  —  #mammal  /fixtures/tags/mammal.txt  [missing]",
  "dog doc  —  #dog  /fixtures/tags/dog.txt  [missing]",
  "dog plant doc  —  #dog  #plant  /fixtures/tags/dog-plant.txt  [missing]",
}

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

local TYPES_ROWS = {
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

local function offline(fn)
  H.without_telescope(fn)
end

--- The five argv shapes the plugin may send, and nothing else.
local function assert_five_shapes()
  for _, line in ipairs(H.argv_lines()) do
    local ok = line == "describe\t--json"
      or line == H.FIND_LINE
      or line:match("^find\t%-%-json\t%-%-limit\t5000\t%-%-tag=")
      or line:match("^find\t%-%-json\t%-%-limit\t5000\t%-%-type=")
      or line:match("^show\t%-%-json\t%-%-\t.")
    assert(ok, "an argv outside the five shapes: " .. vim.inspect(line))
  end
end

describe("the vim.ui.select fallback", function()
  local sel

  before_each(function()
    H.reset()
    H.setup()
    vim.env.HOME = "/TMP"
    package.loaded["nvim-web-devicons"] = nil
    sel = H.capture_select()
  end)
  after_each(function()
    package.loaded["nvim-web-devicons"] = nil
    H.cleanup()
  end)

  --- `:Hali find` over these records; returns the Resources call.
  local function find_menu(records)
    H.serve({ records = records })
    vim.cmd("Hali find")
    return sel.wait(1)
  end

  --- `:Hali find` over one record, then choose it; returns the actions call.
  local function actions_of(record)
    find_menu({ record })
    sel.choose(sel.calls[1], 1)
    return sel.wait(2)
  end

  describe("the Resources menu (3a)", function()
    it("shows every Resource of find, with the plain lines of the Telescope entries", function()
      H.serve({ stdout = TAGS })
      offline(function()
        vim.cmd("Hali find")
        local call = sel.wait(1)
        assert.equal("Hali: Resources", call.opts.prompt)
        assert.equal("hali.resource", call.opts.kind)
        assert.same(TAG_LINES, sel.lines(call))
        local ids = {}
        for _, item in ipairs(call.items) do
          table.insert(ids, item.id)
        end
        assert.same({
          "0192f0c4-0000-7000-8000-000000000102",
          "0192f0c4-0000-7000-8000-000000000103",
          "0192f0c4-0000-7000-8000-000000000109",
        }, ids)
        H.settle(200)
        assert.is_false(H.picker_open())
        assert.equal(1, #sel.calls)
      end)
      assert.same({ H.FIND_LINE }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
      assert.equal("", vim.v.errmsg)
    end)

    it("marks what opens externally, and shows paths relative to the home directory", function()
      H.serve({ stdout = OPEN_CONFIG })
      offline(function()
        vim.cmd("Hali find")
        assert.same({
          "notes  —  ~/files/notes.txt",
          "README  —  ~/files/README.md  ↗",
          "page  —  ~/files/page.html",
          "paper  —  ~/files/paper.pdf",
          "icon  —  ~/files/icon.svg",
          "data  —  ~/files/data.csv  ↗",
          "run  —  ~/files/run.sh",
          "app  —  ~/files/app.desktop  ↗",
        }, sel.lines(sel.wait(1)))
      end)
    end)

    it("joins types with commas and gives each tag its own #id", function()
      offline(function()
        local call = find_menu({
          H.record({
            title = "x",
            types = { "Note", "Doc" },
            tags = { { id = "a", label = "A" }, { id = "b", label = "B" } },
            path = "/TMP/files/x.txt",
          }),
        })
        assert.same({ "x  Note, Doc  #a  #b  ~/files/x.txt" }, sel.lines(call))
      end)
    end)

    it("shows no devicon, even when nvim-web-devicons is installed", function()
      package.loaded["nvim-web-devicons"] = {
        get_icon = function()
          return "@", "HaliSpecIcon"
        end,
      }
      offline(function()
        local call = find_menu({ H.record({ title = "x", path = "/TMP/files/x.txt" }) })
        assert.same({ "x  —  ~/files/x.txt" }, sel.lines(call))
      end)
    end)

    it("escapes each piece of a hostile record, never showing a control character", function()
      offline(function()
        local call = find_menu({
          H.record({
            title = "a\nb\u{202e}c",
            types = { "No\nte" },
            tags = { { id = "t\27g", label = "t" } },
            path = "/TMP/x\ny.txt",
          }),
        })
        local line = sel.lines(call)[1]
        assert.equal("a\\u{a}b\\u{202e}c  No\\u{a}te  #t\\u{1b}g  ~/x\\u{a}y.txt", line)
        assert.is_nil(line:find("%c"))
      end)
    end)

    it("cuts a long title at 120 characters", function()
      offline(function()
        local call = find_menu({ H.record({ title = ("x"):rep(200), path = "/TMP/files/x.txt" }) })
        assert.equal(("x"):rep(119) .. "…  —  ~/files/x.txt", sel.lines(call)[1])
      end)
    end)

    it("says there are no Resources, and shows no menu", function()
      H.serve({ stdout = EMPTY_FIND })
      offline(function()
        vim.cmd("Hali find")
        assert.equal("hali: no Resources", H.wait_note(INFO, 3000))
        H.settle(200)
        assert.same({}, sel.calls)
      end)
    end)

    it("warns that the answer was truncated, and still shows the menu", function()
      H.serve({ stdout = TRUNCATED_FIND })
      offline(function()
        vim.cmd("Hali find")
        local call = sel.wait(1)
        assert.same({ "notes  —  ~/files/notes.txt" }, sel.lines(call))
        assert.matches("showing 1 of 2", H.notes_text(WARN), 1, true)
      end)
    end)

    it("shows an error envelope with the suggested command, and no menu", function()
      H.serve({ stderr = UNKNOWN, exit = 1 })
      offline(function()
        vim.cmd("Hali find")
        assert.matches("Suggested command", H.wait_note(ERROR, 3000), 1, true)
        H.settle(200)
        assert.same({}, sel.calls)
      end)
    end)
  end)

  describe("the actions menu (3b)", function()
    local function file_record(extra)
      local path = H.tmpdir() .. "/note.txt"
      H.write(path, "hello\n")
      return H.record(vim.tbl_extend("force", { title = "note", path = path }, extra or {}))
    end

    it("opens after a Resource is chosen, with the six actions in order", function()
      local record = file_record()
      offline(function()
        local menu = actions_of(record)
        assert.equal("hali.action", menu.opts.kind)
        assert.equal("Hali: note", menu.opts.prompt)
        assert.same(ACTIONS, sel.lines(menu))
        assert.equal(2, #sel.calls)
      end)
    end)

    it("escapes the title in the prompt and cuts it at 60 characters", function()
      offline(function()
        local menu = actions_of(H.record({ title = "a\nb\u{202e}c" }))
        assert.equal("Hali: a\\u{a}b\\u{202e}c", menu.opts.prompt)
        local escaped = ("\\u{a}"):rep(30)
        H.reset_ui()
        sel = H.capture_select()
        menu = actions_of(H.record({ title = ("\n"):rep(30) }))
        assert.equal("Hali: " .. escaped:sub(1, 59) .. "…", menu.opts.prompt)
        H.reset_ui()
        sel = H.capture_select()
        menu = actions_of(H.record({ title = ("t"):rep(100) }))
        assert.equal("Hali: " .. ("t"):rep(59) .. "…", menu.opts.prompt)
      end)
    end)

    it("opens the file with `open`", function()
      local record = file_record()
      offline(function()
        local menu = actions_of(record)
        sel.pick(menu, 1)
        assert.equal(1, #H.buffers_named(record.path))
        assert.equal(record.path, vim.api.nvim_buf_get_name(0))
        assert.equal("", H.notes_text(WARN))
      end)
    end)

    it("opens a vertical split with `open in a vertical split`", function()
      local record = file_record()
      offline(function()
        sel.pick(actions_of(record), 2)
        assert.equal(2, #vim.api.nvim_tabpage_list_wins(0))
        assert.equal("row", vim.fn.winlayout()[1])
        assert.equal(record.path, vim.api.nvim_buf_get_name(0))
      end)
    end)

    it("opens a split with `open in a split`", function()
      local record = file_record()
      offline(function()
        sel.pick(actions_of(record), 3)
        assert.equal(2, #vim.api.nvim_tabpage_list_wins(0))
        assert.equal("col", vim.fn.winlayout()[1])
        assert.equal(record.path, vim.api.nvim_buf_get_name(0))
      end)
    end)

    it("opens a tab with `open in a tab`", function()
      local record = file_record()
      offline(function()
        sel.pick(actions_of(record), 4)
        assert.equal(2, #vim.api.nvim_list_tabpages())
        assert.equal(record.path, vim.api.nvim_buf_get_name(0))
      end)
    end)

    it("hands the file to the system opener with `open with the system opener`", function()
      local record = file_record()
      offline(function()
        sel.pick(actions_of(record), 5)
        assert.same({ vim.uri_from_fname(record.path) }, H.ui_open_calls())
        assert.same({}, H.buffers_named(record.path))
      end)
    end)

    it("yanks the absolute path with `yank the path`", function()
      local record = file_record()
      offline(function()
        sel.pick(actions_of(record), 6)
        assert.equal(record.path, vim.fn.getreg(vim.v.register))
        assert.equal("hali: yanked " .. record.path, H.wait_note(INFO, 3000))
        assert.same({}, H.ui_open_calls())
      end)
    end)

    it("sends a Resource that does not open in a buffer to the system opener", function()
      local record = file_record({ editable = false, media_type = "application/pdf" })
      offline(function()
        sel.pick(actions_of(record), 1)
        assert.same({ vim.uri_from_fname(record.path) }, H.ui_open_calls())
        assert.same({}, H.buffers_named(record.path))
      end)
    end)

    it("gives a Missing Resource the relink notice and opens nothing", function()
      local record = file_record({ missing = true })
      for index = 1, 5 do
        H.reset_ui()
        sel = H.capture_select()
        offline(function()
          sel.pick(actions_of(record), index)
          assert.matches("hali relink", H.wait_note(WARN, 3000), 1, true)
          assert.same({}, H.buffers_named(record.path), ACTIONS[index])
          assert.same({}, H.ui_open_calls(), ACTIONS[index])
        end)
      end
    end)

    it("still yanks the path of a Missing Resource", function()
      local record = file_record({ missing = true })
      offline(function()
        sel.pick(actions_of(record), 6)
        assert.equal(record.path, vim.fn.getreg(vim.v.register))
      end)
    end)

    it("refuses a path that is not absolute, as the Telescope actions do", function()
      offline(function()
        sel.pick(actions_of(H.record({ path = "relative/x.txt" })), 1)
        assert.matches("not an absolute path", H.wait_note(WARN, 3000), 1, true)
      end)
    end)

    it("does nothing when the Resources menu is cancelled", function()
      offline(function()
        local call = find_menu({ file_record() })
        sel.cancel(call)
        H.settle(200)
        assert.equal(1, #sel.calls)
        assert.same({}, H.notes)
        assert.same({}, H.ui_open_calls())
      end)
    end)

    it("does nothing when the actions menu is cancelled", function()
      local record = file_record()
      offline(function()
        sel.cancel(actions_of(record))
        H.settle(200)
        assert.equal(2, #sel.calls)
        assert.same({}, H.notes)
        assert.same({}, H.buffers_named(record.path))
        assert.same({}, H.ui_open_calls())
      end)
    end)
  end)

  describe("the Concept and Type menus (3c)", function()
    it(":Hali concepts shows the tree lines, then the Resources of the chosen Concept", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS })
      offline(function()
        vim.cmd("Hali concepts")
        local call = sel.wait(1)
        assert.equal("Hali: Concepts", call.opts.prompt)
        assert.equal("hali.concept", call.opts.kind)
        assert.same(TAGS_ROWS, sel.lines(call))
        sel.choose(call, 3)
        local resources = sel.wait(2)
        assert.equal("Hali: Concept mammal", resources.opts.prompt)
        assert.equal("hali.resource", resources.opts.kind)
        assert.same(TAG_LINES, sel.lines(resources))
        assert.is_false(H.picker_open())
      end)
      assert.same({ DESCRIBE_LINE, MAMMAL_LINE }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
    end)

    it(":Hali types shows the tree lines, then the Resources of the chosen Type", function()
      H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
      H.route({ sub = "find", ref = "--type=Document", stdout = TYPE_FIND })
      offline(function()
        vim.cmd("Hali types")
        local call = sel.wait(1)
        assert.equal("Hali: Types", call.opts.prompt)
        assert.equal("hali.type", call.opts.kind)
        assert.same(TYPES_ROWS, sel.lines(call))
        sel.choose(call, 1)
        local resources = sel.wait(2)
        assert.equal("Hali: Type Document", resources.opts.prompt)
        assert.equal("hali.resource", resources.opts.kind)
        assert.same({
          "r1  Paper  #ml  /fixtures/types/r1.txt  [missing]",
          "r2  Document  /fixtures/types/r2.txt  [missing]",
        }, sel.lines(resources))
      end)
      assert.same({ DESCRIBE_LINE, DOCUMENT_LINE }, H.argv_lines())
    end)

    it("works from a Concept that appears twice, at either row", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=dog", stdout = TAGS })
      offline(function()
        vim.cmd("Hali concepts")
        sel.choose(sel.wait(1), 6)
        assert.equal("Hali: Concept dog", sel.wait(2).opts.prompt)
      end)
      assert.same({ DESCRIBE_LINE, H.find_line("--tag=dog") }, H.argv_lines())
    end)

    it("reaches the Resource actions from a chosen Concept", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS })
      offline(function()
        vim.cmd("Hali concepts")
        sel.choose(sel.wait(1), 3)
        sel.choose(sel.wait(2), 2)
        local menu = sel.wait(3)
        assert.equal("hali.action", menu.opts.kind)
        assert.equal("Hali: dog doc", menu.opts.prompt)
        sel.pick(menu, 1)
        assert.matches("hali relink", H.wait_note(WARN, 3000), 1, true)
      end)
    end)

    it("does nothing more when the tree menu is cancelled", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      offline(function()
        vim.cmd("Hali concepts")
        sel.cancel(sel.wait(1))
        H.settle(300)
        assert.equal(1, #sel.calls)
      end)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
      assert.same({}, H.notes)
    end)

    it("shows the messages of the tree, and no menu", function()
      H.serve({ stdout = EMPTY_DESCRIBE })
      offline(function()
        vim.cmd("Hali concepts")
        assert.equal("hali: no Concepts yet", H.wait_note(INFO, 3000))
        H.reset_ui()
        sel = H.capture_select()
        vim.cmd("Hali types")
        assert.equal("hali: no Types yet", H.wait_note(INFO, 3000))
        H.settle(200)
        assert.same({}, sel.calls)
      end)
      assert.same({ DESCRIBE_LINE, DESCRIBE_LINE }, H.argv_lines())
    end)

    it("shows an error when describe fails, and no menu", function()
      H.serve({ stderr = LOCKED, exit = 3 })
      offline(function()
        vim.cmd("Hali types")
        assert.matches("store lock", H.wait_note(ERROR, 3000), 1, true)
        H.settle(200)
        assert.same({}, sel.calls)
      end)
    end)

    it("says no Resources are tagged when find is empty", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stdout = EMPTY_FIND })
      offline(function()
        vim.cmd("Hali concepts")
        sel.choose(sel.wait(1), 3)
        assert.equal(
          "hali: no Resources tagged mammal or a narrower Concept",
          H.wait_note(INFO, 3000)
        )
        H.settle(200)
        assert.equal(1, #sel.calls)
      end)
    end)

    it("shows an error envelope of find with the suggested command, and no menu", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stderr = UNKNOWN, exit = 1 })
      offline(function()
        vim.cmd("Hali concepts")
        sel.choose(sel.wait(1), 3)
        assert.matches("Suggested command", H.wait_note(ERROR, 3000), 1, true)
        H.settle(200)
        assert.equal(1, #sel.calls)
      end)
    end)

    it("escapes a hostile label and id in the tree line and the title", function()
      H.route({
        sub = "describe",
        stdout_text = H.describe({ H.concept("a\nb\27c", "lab\ne\27l\u{202e}x", {}) }),
      })
      offline(function()
        vim.cmd("Hali concepts")
        local line = sel.lines(sel.wait(1))[1]
        assert.equal("lab\\u{a}e\\u{1b}l\\u{202e}x  #a\\u{a}b\\u{1b}c", line)
        assert.is_nil(line:find("%c"))
      end)
    end)

    it("refuses a Concept id with a NUL: a notification, and no find", function()
      H.route({ sub = "describe", stdout_text = H.describe({ H.concept("a\0b", "nul", {}) }) })
      offline(function()
        vim.cmd("Hali concepts")
        local call = sel.wait(1)
        assert.same({ "nul  #a\\u{0}b" }, sel.lines(call))
        sel.choose(call, 1)
        assert.matches("NUL", H.wait_note(ERROR, 3000), 1, true)
        H.settle(200)
        assert.equal(1, #sel.calls)
      end)
      assert.same({ DESCRIBE_LINE }, H.argv_lines())
    end)

    for _, move in ipairs({ "enew", "tabnew" }) do
      it("shows no Resources menu when the user went away with :" .. move, function()
        H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
        H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS, sleep = 1 })
        offline(function()
          vim.cmd("Hali concepts")
          sel.choose(sel.wait(1), 3)
          -- The `find` is spawned (a tick after the choice, once the menu is closed), then the
          -- user goes away while it sleeps.
          assert.is_true(vim.wait(3000, function()
            return #H.argv_lines() >= 2
          end, 10))
          vim.cmd(move)
          assert.is_true(vim.wait(5000, function()
            return #H.done_lines() > 0
          end, 20))
          H.settle(400)
          assert.equal(1, #sel.calls)
          assert.equal("", H.notes_text(ERROR))
        end)
      end)
    end
  end)

  describe(":Hali related (3d)", function()
    it("shows one line per relation, starting with the direction and the relation id", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      offline(function()
        vim.cmd("Hali related")
        local call = sel.wait(1)
        assert.equal("Hali: related to r1", call.opts.prompt)
        assert.equal("hali.resource", call.opts.kind)
        assert.same({
          "-> dcterms:isPartOf  r2  —  /fixtures/relations/r2.txt  [missing]",
          "<- annotates  r3  —  #ml  /fixtures/relations/r3.txt  [missing]",
          "<- dcterms:relation  r3  —  #ml  /fixtures/relations/r3.txt  [missing]",
          "<- prov:wasDerivedFrom  r4  Note  #ml  /fixtures/relations/r4.txt  [missing]",
        }, sel.lines(call))
        -- A line is one relation, but the item is the other Resource.
        assert.equal(
          "0192f0c4-0000-7000-8000-000000000702",
          call.items[1].id or call.items[1].resource.id
        )
      end)
      assert.same({ H.show_line(path) }, H.argv_lines())
    end)

    it("reaches the Resource actions of a related Resource", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      offline(function()
        vim.cmd("Hali related")
        sel.choose(sel.wait(1), 2)
        local menu = sel.wait(2)
        assert.equal("hali.action", menu.opts.kind)
        assert.equal("Hali: r3", menu.opts.prompt)
        assert.same(ACTIONS, sel.lines(menu))
        sel.pick(menu, 1)
        assert.matches("hali relink", H.wait_note(WARN, 3000), 1, true)
      end)
    end)

    it("says a Resource has no relations, and shows no menu", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = SHOW })
      offline(function()
        vim.cmd("Hali related")
        assert.matches("has no relations", H.wait_note(INFO, 3000), 1, true)
        H.settle(200)
        assert.same({}, sel.calls)
      end)
    end)

    it("warns for a buffer that holds no file, and runs nothing", function()
      vim.cmd("enew")
      offline(function()
        vim.cmd("Hali related")
        assert.matches("needs a buffer that holds a file", H.wait_note(WARN, 3000), 1, true)
      end)
      assert.same({}, sel.calls)
      assert.same({}, H.argv_lines())
    end)

    it("shows no menu when the user left the buffer before show answered", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS, sleep = 1 })
      offline(function()
        vim.cmd("Hali related")
        vim.cmd("enew")
        assert.is_true(vim.wait(5000, function()
          return #H.done_lines() > 0
        end, 20))
        H.settle(400)
        assert.same({}, sel.calls)
      end)
    end)
  end)

  describe("every argv stays one of the five shapes (3e)", function()
    it("spawns only describe, find (with --tag= or --type=) and show", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS })
      H.route({ sub = "find", stdout = TAGS })
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      offline(function()
        vim.cmd("Hali find")
        sel.choose(sel.wait(1), 1)
        vim.cmd("Hali concepts")
        sel.choose(sel.wait(3), 3)
        vim.cmd("Hali related")
        sel.wait(5)
      end)
      assert_five_shapes()
      assert.is_true(#H.argv_lines() >= 4)
    end)
  end)

  describe(":Hali info (3f)", function()
    it("opens its float without Telescope", function()
      local path = H.edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = SHOW })
      offline(function()
        vim.cmd("Hali info")
        local _, buf = H.wait_float()
        assert.matches("notes", table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
        assert.equal("", H.notes_text(ERROR))
      end)
      assert.same({}, sel.calls)
    end)
  end)

  describe("with Telescope", function()
    it("keeps the Telescope picker and never calls vim.ui.select", function()
      H.serve({ stdout = TAGS })
      vim.cmd("Hali find")
      H.wait_for_picker(3)
      assert.same({}, sel.calls)
    end)

    it("keeps the Telescope tree and never calls vim.ui.select", function()
      H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
      vim.cmd("Hali concepts")
      H.wait_for_picker(9)
      assert.same({}, sel.calls)
    end)
  end)

  describe("the module (3g)", function()
    local function read(name)
      return table.concat(vim.fn.readfile(H.root .. "/lua/hali/" .. name), "\n")
    end

    it("exists, and needs no Telescope and no preview", function()
      assert.equal(1, vim.fn.filereadable(H.root .. "/lua/hali/select.lua"))
      local text = read("select.lua")
      assert.is_nil(text:find('require("telescope', 1, true))
      assert.is_nil(text:find("require('telescope", 1, true))
      assert.is_nil(text:find("hali.preview", 1, true))
      assert.is_truthy(text:find("vim.ui.select", 1, true))
    end)

    it("leaves no module saying that the pickers need telescope.nvim", function()
      for _, file in ipairs(vim.fn.glob(H.root .. "/lua/hali/*.lua", false, true)) do
        local text = table.concat(vim.fn.readfile(file), "\n")
        assert.is_nil(
          text:find("the pickers need telescope.nvim", 1, true),
          file .. " still says the pickers need telescope.nvim"
        )
      end
    end)
  end)
end)
