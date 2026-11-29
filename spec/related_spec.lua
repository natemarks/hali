-- #31 goal map 5a-5d: `:Hali related`, the Resources related to the current buffer's Resource.
-- One entry per `relations[]` item of `hali show`; the entry's value is the nested Resource
-- record, and `entry:display()` starts with `-> <relation id>  ` or `<- <relation id>  `.
local H = require("spec.helpers")

local RELATIONS = "cli_relation__show_relations_json"
local SHOW = "cli_resource__show_json"
local UNKNOWN = "cli_resource__show_unknown_resource_json_envelope"
local LOCKED = "cli_lock__store_locked_json_envelope"
local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

local R2 = "0192f0c4-0000-7000-8000-000000000702"
local R3 = "0192f0c4-0000-7000-8000-000000000703"
local R4 = "0192f0c4-0000-7000-8000-000000000704"

local edit = H.edit

--- A `show` answer for a Resource with these relations.
local function show_with(record, relations)
  return H.show_resource(record, { relations = relations })
end

describe(":Hali related", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("the entries (5a)", function()
    it("runs show on the buffer's path and lists every relation in the CLI's order", function()
      local path = edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(4)
      assert.same({ H.show_line(path) }, H.argv_lines())
      local texts = H.displays(picker)
      assert.is_true(vim.startswith(texts[1], "-> dcterms:isPartOf  r2"), texts[1])
      assert.is_true(vim.startswith(texts[2], "<- annotates  r3"), texts[2])
      assert.is_true(vim.startswith(texts[3], "<- dcterms:relation  r3"), texts[3])
      assert.is_true(vim.startswith(texts[4], "<- prov:wasDerivedFrom  r4"), texts[4])
      local ids = {}
      for _, record in ipairs(H.picker_records(picker)) do
        table.insert(ids, record.id)
      end
      assert.same({ R2, R3, R3, R4 }, ids)
      assert.equal("r2", H.picker_records(picker)[1].title)
      assert.equal("Hali: related to r1", picker.prompt_title)
    end)

    it("dims a Missing Resource as the find picker does", function()
      local path = edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(4)
      for i = 1, 4 do
        local text, highlights = picker.manager:get_entry(i):display()
        local found = false
        for _, highlight in ipairs(highlights) do
          if highlight[2] == "HaliMissing" and highlight[1][2] == #text then
            found = true
          end
        end
        assert.is_true(found, "entry " .. i .. " is not dimmed: " .. text)
        assert.matches("[missing]", text, 1, true)
      end
    end)

    it("passes a path with spaces and shell metacharacters as one argument", function()
      local path = edit(H.tmpdir() .. "/a b;$(x) 'q'.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      vim.cmd("Hali related")
      H.wait_for_picker(4)
      assert.same({ H.show_line(path) }, H.argv_lines())
    end)
  end)

  describe("the match, the actions and the preview (5b)", function()
    it("matches the relation id", function()
      local path = edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(4)
      picker:set_prompt("annotates")
      picker = H.wait_for_picker(1)
      assert.is_true(vim.startswith(H.displays(picker)[1], "<- annotates  r3"))
    end)

    it("gives the relink notice for a Missing Resource and opens nothing", function()
      local path = edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(4)
      H.select(picker, R2)
      H.press("<CR>")
      assert.matches("hali relink", H.wait_note(WARN, 3000), 1, true)
      assert.same({}, H.buffers_named("/fixtures/relations/r2.txt"))
      assert.same({}, H.ui_open_calls())
    end)

    it("opens a related file that exists", function()
      local dir = H.tmpdir()
      local path = edit(dir .. "/host.txt")
      local target = dir .. "/target.txt"
      H.write(target, "target\n")
      local host = H.record({ title = "host", path = path })
      local other = H.record({
        id = "0192f0c4-0000-7000-8000-0000000000bb",
        title = "target",
        path = target,
      })
      H.route({
        sub = "show",
        ref = path,
        resource = show_with(host, {
          { direction = "out", relation = "dcterms:references", resource = other },
        }),
      })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(1)
      assert.equal("Hali: related to host", picker.prompt_title)
      H.select(picker, other.id)
      H.press("<CR>")
      assert.is_true(vim.wait(3000, function()
        return vim.api.nvim_buf_get_name(0) == target
      end, 20))
      assert.is_false(H.picker_open())
    end)

    it("previews the entry the cursor is on, asking show for its id", function()
      H.wide()
      local path = edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(4)
      assert.is_truthy(picker.previewer)
      H.select(picker, R4)
      H.wait_shown(R4)
      H.wait_preview(picker, "r4")
    end)
  end)

  describe("no relations, not cataloged and other failures (5c)", function()
    it("says the Resource has no relations, and opens no picker", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stdout = SHOW })
      vim.cmd("Hali related")
      assert.equal("hali: notes has no relations", H.wait_note(INFO, 3000))
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.same({ H.show_line(path) }, H.argv_lines())
    end)

    it("says what :Hali info says for a file that is not cataloged, quoted for a shell", function()
      local path = edit(H.tmpdir() .. "/a b's.txt")
      H.route({ sub = "show", ref = path, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      local from_info = H.wait_note(INFO, 3000)
      H.reset_ui()
      vim.cmd("edit " .. vim.fn.fnameescape(path))
      vim.cmd("Hali related")
      local shown = H.wait_note(INFO, 3000)
      assert.equal(from_info, shown)
      assert.matches("hali add '" .. vim.fs.dirname(path) .. "/a b'\\''s.txt'", shown, 1, true)
      H.settle(200)
      assert.is_false(H.picker_open())
      assert.equal("", H.notes_text(ERROR))
      for _, line in ipairs(H.argv_lines()) do
        assert.equal(H.show_line(path), line)
      end
    end)

    it("leaves a plain path bare in the hali add command", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali related")
      assert.equal(
        "hali: " .. path .. " is not cataloged. Catalog it with (POSIX shell):\nhali add " .. path,
        H.wait_note(INFO, 3000)
      )
    end)

    for _, case in ipairs({
      {
        "an unnamed buffer",
        function()
          vim.cmd("enew")
        end,
      },
      {
        "a nofile buffer",
        function()
          vim.cmd("enew")
          vim.api.nvim_buf_set_name(0, H.tmpdir() .. "/scratch")
          vim.bo.buftype = "nofile"
        end,
      },
      {
        "a help buffer",
        function()
          vim.cmd("help")
        end,
      },
      {
        "a buffer named oil:///x",
        function()
          vim.cmd("enew")
          vim.api.nvim_buf_set_name(0, "oil:///x")
        end,
      },
    }) do
      it("warns and runs nothing in " .. case[1], function()
        case[2]()
        H.route({ sub = "show", stdout = RELATIONS })
        vim.cmd("Hali related")
        assert.is_true(H.wait_note(WARN, 3000) ~= "")
        H.settle(200)
        assert.is_false(H.picker_open())
        assert.same({}, H.argv_lines())
      end)
    end

    it("shows an error when the store is locked", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stderr = LOCKED, exit = 3 })
      vim.cmd("Hali related")
      assert.matches("store lock", H.wait_note(ERROR, 3000), 1, true)
      H.settle(200)
      assert.is_false(H.picker_open())
    end)

    it("shows an error for a non-JSON failure too", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stderr_text = "boom: it broke\n", exit = 2 })
      vim.cmd("Hali related")
      assert.matches("boom: it broke", H.wait_note(ERROR, 3000), 1, true)
      assert.is_false(H.picker_open())
    end)
  end)

  describe("timing and hostile text (5d)", function()
    it("opens no picker when the buffer changed before show answered", function()
      local path = edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS, sleep = 0.5 })
      vim.cmd("Hali related")
      vim.cmd("enew")
      assert.is_true(vim.wait(5000, function()
        return #H.done_lines() > 0
      end, 20))
      H.settle(300)
      assert.is_false(H.picker_open())
      assert.same({ H.show_line(path) }, H.argv_lines())
    end)

    it("returns before show answers", function()
      local path = edit(H.tmpdir() .. "/r1.txt")
      H.route({ sub = "show", ref = path, stdout = RELATIONS, sleep = 0.3 })
      local started = vim.uv.hrtime()
      vim.cmd("Hali related")
      local elapsed_ms = (vim.uv.hrtime() - started) / 1e6
      assert.is_true(elapsed_ms < 200, "the command blocked for " .. elapsed_ms .. " ms")
      assert.is_false(H.picker_open())
      H.wait_for_picker(4)
    end)

    it("shows a relation id and a title escaped, and cuts a long title at 60 characters", function()
      local path = edit(H.tmpdir() .. "/host.txt")
      local other = H.record({ title = "other", path = "/TMP/files/other.txt" })
      local host = H.record({ title = ("t"):rep(100), path = path })
      H.route({
        sub = "show",
        ref = path,
        resource = show_with(host, {
          { direction = "in", relation = "bad\27id\n", resource = other },
        }),
      })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(1)
      local text = H.displays(picker)[1]
      assert.is_true(vim.startswith(text, "<- bad\\u{1b}id\\u{a}  other"), text)
      assert.is_nil(text:find("[%c]"))
      assert.equal("Hali: related to " .. ("t"):rep(59) .. "…", picker.prompt_title)
    end)

    it("escapes a title with a control character", function()
      local path = edit(H.tmpdir() .. "/host.txt")
      local other = H.record({ title = "other", path = "/TMP/files/other.txt" })
      local host = H.record({ title = "a\27b", path = path })
      H.route({
        sub = "show",
        ref = path,
        resource = show_with(host, {
          { direction = "out", relation = "dcterms:references", resource = other },
        }),
      })
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(1)
      assert.equal("Hali: related to a\\u{1b}b", picker.prompt_title)
    end)
  end)
end)
