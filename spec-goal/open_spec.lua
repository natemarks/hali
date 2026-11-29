-- #29 goal map 4a-4g: what the picker keys do with a Resource.
local H = require("spec.helpers")

local OPEN = "cli_open__find_open_config_json" -- eight Resources under /TMP/files
local TAGS = "cli_find__find_tag_json" -- three Missing Resources under /fixtures/tags
local WARN = vim.log.levels.WARN

--- The launchable media types: the plugin never hands these to the OS opener (#185).
local LAUNCHABLE = {
  "application/x-desktop",
  "application/x-executable",
  "application/x-pie-executable",
  "application/x-sharedlib",
  "application/x-shellscript",
  "application/x-msdownload",
  "application/x-ms-dos-executable",
  "application/vnd.microsoft.portable-executable",
  "application/x-msi",
  "application/x-ms-shortcut",
  "application/vnd.appimage",
  "application/x-iso9660-appimage",
  "application/x-java-archive",
  "application/java-archive",
}

local function resource(title)
  return H.by_title(H.records(OPEN), title)
end

local function missing_resource()
  return H.by_title(H.records(TAGS), "dog doc")
end

describe("the picker actions", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("on an editable Resource", function()
    it("<CR> edits a buffer named exactly its path", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      H.act(notes, "<CR>", 8)
      assert.is_equal(notes.path, vim.api.nvim_buf_get_name(0))
      assert.same({}, H.ui_open_calls())
      assert.is_false(H.picker_open())
    end)

    it("keeps a path with spaces and Ex metacharacters literal, for every opening key", function()
      local dir = H.tmpdir()
      local path = dir .. "/we ird %#|`name.txt"
      H.write(path, "hello\n")
      local record = H.record({ title = "odd", path = path })
      for _, key in ipairs({ "<CR>", "<C-v>", "<C-x>", "<C-t>" }) do
        H.reset()
        H.serve({ records = { record } })
        H.act(record, key, 1)
        assert.is_equal(path, vim.api.nvim_buf_get_name(0), key)
        assert.same({ "hello" }, vim.api.nvim_buf_get_lines(0, 0, -1, false), key)
        assert.is_equal(1, #H.buffers_named(path), key)
      end
    end)

    it("<C-v> opens it in a vertical split", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      H.act(notes, "<C-v>", 8)
      assert.is_equal(notes.path, vim.api.nvim_buf_get_name(0))
      assert.is_equal(2, #vim.api.nvim_tabpage_list_wins(0))
      assert.is_equal("row", vim.fn.winlayout()[1])
    end)

    it("<C-x> opens it in a horizontal split", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      H.act(notes, "<C-x>", 8)
      assert.is_equal(notes.path, vim.api.nvim_buf_get_name(0))
      assert.is_equal(2, #vim.api.nvim_tabpage_list_wins(0))
      assert.is_equal("col", vim.fn.winlayout()[1])
    end)

    it("<C-t> opens it in a new tab", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      H.act(notes, "<C-t>", 8)
      assert.is_equal(notes.path, vim.api.nvim_buf_get_name(0))
      assert.is_equal(2, #vim.api.nvim_list_tabpages())
    end)

    it("<C-o> forces the OS opener", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      H.act(notes, "<C-o>", 8)
      assert.same({ notes.path }, H.ui_open_calls())
      assert.same({}, H.buffers_named(notes.path))
    end)
  end)

  describe("on a Resource that is not editable", function()
    it("<CR> and the split keys hand the path to vim.ui.open once, with no buffer", function()
      local readme = resource("README")
      for _, key in ipairs({ "<CR>", "<C-v>", "<C-x>", "<C-t>" }) do
        H.reset()
        H.serve({ stdout = OPEN })
        H.act(readme, key, 8)
        assert.same({ readme.path }, H.ui_open_calls(), key)
        assert.same({}, H.buffers_named(readme.path), key)
        assert.is_equal(1, #vim.api.nvim_tabpage_list_wins(0), key)
        assert.is_equal(1, #vim.api.nvim_list_tabpages(), key)
      end
    end)
  end)

  describe("<C-y>", function()
    it("puts the absolute path in the register and says so", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      H.act(notes, "<C-y>", 8)
      assert.is_equal(notes.path, vim.fn.getreg(vim.v.register))
      assert.matches(notes.path, H.notes_text(vim.log.levels.INFO), 1, true)
      assert.same({}, H.ui_open_calls())
      assert.is_false(H.picker_open())
    end)

    it("yanks the path of a Missing Resource too", function()
      H.serve({ stdout = TAGS })
      local missing = missing_resource()
      H.act(missing, "<C-y>", 3)
      assert.is_equal(missing.path, vim.fn.getreg(vim.v.register))
    end)
  end)

  describe("on a Missing Resource", function()
    it("opens nothing and suggests relink, whatever the key", function()
      local missing = missing_resource()
      for _, key in ipairs({ "<CR>", "<C-v>", "<C-x>", "<C-t>", "<C-o>" }) do
        H.reset()
        H.serve({ stdout = TAGS })
        H.act(missing, key, 3)
        assert.same({}, H.buffers_named(missing.path), key)
        assert.same({}, H.ui_open_calls(), key)
        assert.matches("hali relink", H.notes_text(WARN), 1, true)
        assert.is_false(H.picker_open(), key)
        assert.is_equal(1, #vim.api.nvim_tabpage_list_wins(0), key)
        assert.is_equal(1, #vim.api.nvim_list_tabpages(), key)
        assert.same({ H.FIND_LINE }, H.argv_lines(), key)
      end
    end)
  end)

  describe("on a launchable Resource (#185)", function()
    it("never hands app.desktop to the OS opener, with any opening key", function()
      local desktop = resource("app")
      for _, key in ipairs({ "<CR>", "<C-v>", "<C-x>", "<C-t>", "<C-o>" }) do
        H.reset()
        H.serve({ stdout = OPEN })
        H.act(desktop, key, 8)
        assert.same({}, H.ui_open_calls(), key)
        assert.is_not.equal("", H.notes_text(WARN), key)
        assert.same({}, H.buffers_named(desktop.path), key)
      end
    end)

    it("still edits an editable shell script on <CR>", function()
      H.serve({ stdout = OPEN })
      local script = resource("run")
      H.act(script, "<CR>", 8)
      assert.is_equal(script.path, vim.api.nvim_buf_get_name(0))
      assert.same({}, H.ui_open_calls())
    end)

    it("refuses an editable shell script on <C-o>", function()
      H.serve({ stdout = OPEN })
      local script = resource("run")
      H.act(script, "<C-o>", 8)
      assert.same({}, H.ui_open_calls())
      assert.is_not.equal("", H.notes_text(WARN))
      assert.same({}, H.buffers_named(script.path))
    end)

    it("refuses exactly the listed media types, in any letter case", function()
      local open = require("hali.open")
      for _, media_type in ipairs(LAUNCHABLE) do
        for _, spelled in ipairs({ media_type, media_type:upper() }) do
          for _, editable in ipairs({ true, false }) do
            H.reset()
            local record = H.record({ media_type = spelled, editable = editable })
            open.run(record, "system")
            assert.same({}, H.ui_open_calls(), spelled)
            assert.is_not.equal("", H.notes_text(WARN), spelled)
          end
        end
      end
    end)

    it("hands any other media type to the OS opener", function()
      local open = require("hali.open")
      for _, media_type in ipairs({ "application/pdf", "application/x-desktops" }) do
        H.reset()
        local record = H.record({ media_type = media_type, editable = false })
        open.run(record, "system")
        assert.same({ record.path }, H.ui_open_calls(), media_type)
      end
    end)
  end)
end)
