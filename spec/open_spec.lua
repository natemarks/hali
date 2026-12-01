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
      assert.same({ vim.uri_from_fname(notes.path) }, H.ui_open_calls())
      assert.same({}, H.buffers_named(notes.path))
    end)
  end)

  describe("on a Resource that is not editable", function()
    it(
      "<CR> and the split keys hand the file:// URI of the path to vim.ui.open once, with no buffer",
      function()
        local readme = resource("README")
        for _, key in ipairs({ "<CR>", "<C-v>", "<C-x>", "<C-t>" }) do
          H.reset()
          H.serve({ stdout = OPEN })
          H.act(readme, key, 8)
          assert.same({ vim.uri_from_fname(readme.path) }, H.ui_open_calls(), key)
          assert.same({}, H.buffers_named(readme.path), key)
          assert.is_equal(1, #vim.api.nvim_tabpage_list_wins(0), key)
          assert.is_equal(1, #vim.api.nvim_list_tabpages(), key)
        end
      end
    )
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
        assert.same({ vim.uri_from_fname(record.path) }, H.ui_open_calls(), media_type)
      end
    end)
  end)

  describe("the argument of vim.ui.open (reviewer 3)", function()
    it("is a file:// URI, so the opener cannot expand $VARIABLES in the path", function()
      local open = require("hali.open")
      for _, path in ipairs({ "/tmp/$HOME/a.pdf", "/tmp/${USER}x/a.pdf", "/tmp/a b/%HOME%.pdf" }) do
        H.reset()
        local record = H.record({ path = path, media_type = "application/pdf", editable = false })
        open.run(record, "edit")
        assert.same({ vim.uri_from_fname(path) }, H.ui_open_calls(), path)
        assert.matches("^file:///", H.ui_open_calls()[1], path)
      end
    end)
  end)

  describe("a path that is not absolute (security A2)", function()
    local HOWS = { "edit", "split", "vsplit", "tab", "system", "yank" }

    local function named_buffers()
      local names = {}
      for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
        if info.name ~= "" then
          table.insert(names, info.name)
        end
      end
      return names
    end

    it("is refused with a WARN by every action: no buffer, no Ex command, no opener", function()
      local open = require("hali.open")
      local dir = H.tmpdir()
      local paths = {
        "+!touch " .. dir .. "/x",
        "++opt",
        "https://example.invalid/x",
        "file:///etc/passwd",
        "relative/x",
        "-x",
      }
      for _, path in ipairs(paths) do
        for _, how in ipairs(HOWS) do
          for _, editable in ipairs({ true, false }) do
            H.reset()
            local record = H.record({ path = path, editable = editable })
            local label = path .. " / " .. how .. " / editable=" .. tostring(editable)
            assert.is_true(pcall(open.run, record, how), label)
            assert.same({}, H.ui_open_calls(), label)
            assert.same({}, named_buffers(), label)
            assert.is_not.equal("", H.notes_text(WARN), label)
            assert.is_equal("", H.notes_text(vim.log.levels.INFO), label)
            assert.is_equal("", vim.fn.getreg(vim.v.register), label)
            assert.is_equal(1, #vim.api.nvim_tabpage_list_wins(0), label)
            assert.is_equal(1, #vim.api.nvim_list_tabpages(), label)
          end
        end
      end
      assert.same({}, vim.fn.glob(dir .. "/*", false, true))
    end)

    it("never runs the Ex command a `+cmd` path carries, through the picker keys", function()
      local dir = H.tmpdir()
      local record = H.record({ path = "+!touch " .. dir .. "/x", editable = true })
      for _, key in ipairs({ "<CR>", "<C-v>", "<C-x>", "<C-t>", "<C-o>", "<C-y>" }) do
        H.reset()
        H.serve({ records = { record } })
        H.act(record, key, 1)
        assert.same({}, vim.fn.glob(dir .. "/*", false, true), key)
        assert.same({}, H.ui_open_calls(), key)
        assert.same({}, named_buffers(), key)
        assert.is_not.equal("", H.notes_text(WARN), key)
        assert.is_false(H.picker_open(), key)
      end
    end)
  end)

  describe("the launchable check normalises the media type (security A3)", function()
    local MORE = {
      "application/x-sh",
      "text/x-sh",
      "text/x-shellscript",
      "application/x-msdos-program",
      "application/x-ms-ne-executable",
      "application/x-java-jnlp-file",
      "application/vnd.flatpak",
      "application/vnd.flatpak.ref",
      "application/vnd.flatpak.repo",
      "application/vnd.debian.binary-package",
      "application/x-rpm",
      "application/vnd.snap",
      "application/x-mswinurl",
    }

    local function spellings(media_type)
      return {
        media_type,
        media_type:upper(),
        " " .. media_type,
        media_type .. " ",
        "\t" .. media_type .. "\n",
        media_type .. ";charset=x",
        media_type .. "; charset=utf-8",
        " " .. media_type:upper() .. " ; Charset=X ",
      }
    end

    local function all_listed()
      local all = vim.list_extend({}, LAUNCHABLE)
      return vim.list_extend(all, MORE)
    end

    it("refuses every spelling of every listed type through <C-o> and <CR>", function()
      local open = require("hali.open")
      for _, media_type in ipairs(all_listed()) do
        for _, spelled in ipairs(spellings(media_type)) do
          -- <C-o> on an editable Resource, <CR> on a Resource that is not editable.
          for _, case in ipairs({ { "system", true }, { "edit", false } }) do
            H.reset()
            local record = H.record({ media_type = spelled, editable = case[2] })
            open.run(record, case[1])
            local label = vim.inspect(spelled) .. " / " .. case[1]
            assert.same({}, H.ui_open_calls(), label)
            assert.is_not.equal("", H.notes_text(WARN), label)
          end
        end
      end
    end)

    it("still opens other types, in any spelling", function()
      local open = require("hali.open")
      for _, media_type in ipairs({ "application/pdf", "application/x-desktops" }) do
        for _, spelled in ipairs({ media_type, " " .. media_type:upper() .. ";charset=x" }) do
          H.reset()
          local record = H.record({ media_type = spelled, editable = false })
          open.run(record, "edit")
          assert.same({ vim.uri_from_fname(record.path) }, H.ui_open_calls(), spelled)
        end
      end
    end)

    it("treats a null media type as unknown, raising nothing in any action", function()
      local open = require("hali.open")
      for _, how in ipairs({ "edit", "split", "vsplit", "tab", "system", "yank" }) do
        for _, editable in ipairs({ true, false }) do
          H.reset()
          local dir = H.tmpdir()
          local path = H.write(dir .. "/null-type.txt", "x\n")
          local record = H.record({ path = path, media_type = vim.NIL, editable = editable })
          local label = how .. " / editable=" .. tostring(editable)
          assert.is_true(pcall(open.run, record, how), label)
          if how == "system" or (how == "edit" and not editable) then
            assert.same({ vim.uri_from_fname(path) }, H.ui_open_calls(), label)
          end
        end
      end
    end)
  end)

  describe("control characters in the media type (security A13)", function()
    it("never lets a NUL or control character hide a launchable type", function()
      local open = require("hali.open")
      for _, tail in ipairs({ "\0", "\1", "\27", "\127", "\r" }) do
        for _, spelled in ipairs({
          "application/x-desktop" .. tail,
          tail .. "application/x-desktop",
          "application/x-des" .. tail .. "ktop",
        }) do
          H.reset()
          open.run(H.record({ media_type = spelled, editable = false }), "system")
          assert.same({}, H.ui_open_calls(), vim.inspect(spelled))
          assert.is_not.equal("", H.notes_text(WARN), vim.inspect(spelled))
        end
      end
    end)
  end)

  describe("a path with a backslash or control character (security A11)", function()
    local PATHS = { "/tmp/a\\x2e.pdf", "/tmp/a\\.pdf", "/tmp/a\nb.pdf", "/tmp/a\1b.pdf" }

    it("is refused by the system opener with a WARN", function()
      local open = require("hali.open")
      for _, path in ipairs(PATHS) do
        for _, case in ipairs({ { "system", true }, { "edit", false } }) do
          H.reset()
          local record =
            H.record({ path = path, media_type = "application/pdf", editable = case[2] })
          open.run(record, case[1])
          assert.same({}, H.ui_open_calls(), vim.inspect(path))
          assert.is_not.equal("", H.notes_text(WARN), vim.inspect(path))
        end
      end
    end)

    it("is still edited", function()
      local open = require("hali.open")
      local dir = H.tmpdir()
      local path = dir .. "/a\\b.txt"
      H.write(path, "x\n")
      H.reset()
      open.run(H.record({ path = path, media_type = "text/plain", editable = true }), "edit")
      assert.equal(1, #H.buffers_named(path))
      assert.same({}, H.ui_open_calls())
    end)
  end)

  describe("in the picker's normal mode (reviewer 5)", function()
    --- Like H.act, but with the prompt in normal mode.
    local function act_in_normal_mode(record, key, count)
      vim.cmd("Hali find")
      local picker = H.wait_for_picker(count)
      H.select(picker, record.id)
      vim.cmd("stopinsert")
      assert.is_true(
        vim.wait(2000, function()
          return vim.fn.mode() == "n"
        end, 20),
        "the prompt did not reach normal mode"
      )
      H.press(key)
    end

    it("<C-o> forces the OS opener", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      act_in_normal_mode(notes, "<C-o>", 8)
      assert.same({ vim.uri_from_fname(notes.path) }, H.ui_open_calls())
      assert.same({}, H.buffers_named(notes.path))
      assert.is_false(H.picker_open())
    end)

    it("<C-y> puts the path in the register and says so", function()
      H.serve({ stdout = OPEN })
      local notes = resource("notes")
      act_in_normal_mode(notes, "<C-y>", 8)
      assert.is_equal(notes.path, vim.fn.getreg(vim.v.register))
      assert.matches(notes.path, H.notes_text(vim.log.levels.INFO), 1, true)
      assert.is_false(H.picker_open())
    end)
  end)
end)
