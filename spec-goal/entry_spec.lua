-- #29 goal map 3a-3e: how a Resource is shown in the picker. `parts(record)` returns the line
-- and its highlights, a list of `{ { first_byte, end_byte }, group }` (Telescope's convention).
local H = require("spec.helpers")

--- Where `needle` starts in `text` (plain), or nil.
local function at(text, needle)
  return (text:find(needle, 1, true))
end

describe("hali.entry", function()
  local entry

  before_each(function()
    H.reset()
    vim.env.HOME = "/TMP"
    H.unload()
    package.loaded["nvim-web-devicons"] = nil
    entry = require("hali.entry")
  end)
  after_each(function()
    package.loaded["nvim-web-devicons"] = nil
    H.cleanup()
  end)

  local open_config = function()
    return H.records("cli_open__find_open_config_json")
  end

  describe("the devicon", function()
    it("starts the line, with its highlight, when nvim-web-devicons is installed", function()
      package.loaded["nvim-web-devicons"] = {
        get_icon = function()
          return "@", "HaliSpecIcon"
        end,
        get_icon_by_filetype = function()
          return "@", "HaliSpecIcon"
        end,
      }
      local text, highlights = entry.parts(H.by_title(open_config(), "notes"))
      assert.is_equal("@", text:sub(1, 1))
      local found = false
      for _, highlight in ipairs(highlights) do
        if highlight[2] == "HaliSpecIcon" then
          found = true
          assert.same({ 0, 1 }, highlight[1])
        end
      end
      assert.is_true(found, "no HaliSpecIcon highlight in " .. vim.inspect(highlights))
    end)

    it("is left out, without an error, when it is not installed", function()
      local ok, text = pcall(entry.parts, H.by_title(open_config(), "notes"))
      assert.is_true(ok, text)
      assert.is_equal("notes", vim.trim(text):sub(1, 5))
    end)
  end)

  describe("the external marker", function()
    it("marks every non-editable Resource with an arrow", function()
      for _, title in ipairs({ "README", "data", "app" }) do
        local text = entry.parts(H.by_title(open_config(), title))
        assert.is_truthy(at(text, "↗"), title .. " has no arrow: " .. text)
      end
    end)

    it("leaves an editable Resource without one", function()
      for _, title in ipairs({ "notes", "run" }) do
        local text = entry.parts(H.by_title(open_config(), title))
        assert.is_nil(at(text, "↗"), title .. " has an arrow: " .. text)
        assert.is_nil(at(text, "[missing]"))
      end
    end)
  end)

  describe("a Missing Resource", function()
    local missing = function()
      return H.by_title(H.records("cli_find__find_tag_json"), "dog doc")
    end

    it("says [missing] and has no arrow, editable or not", function()
      local text = entry.parts(missing())
      assert.is_truthy(at(text, "[missing]"))
      assert.is_nil(at(text, "↗"))
      local not_editable = vim.tbl_extend("force", missing(), { editable = false })
      text = entry.parts(not_editable)
      assert.is_truthy(at(text, "[missing]"))
      assert.is_nil(at(text, "↗"))
    end)

    it("is dimmed: the whole line is HaliMissing, which links to Comment", function()
      local text, highlights = entry.parts(missing())
      local whole = false
      for _, highlight in ipairs(highlights) do
        if highlight[2] == "HaliMissing" and highlight[1][1] == 0 and highlight[1][2] >= #text then
          whole = true
        end
      end
      assert.is_true(whole, "no whole-line HaliMissing in " .. vim.inspect(highlights))
      local hl = vim.api.nvim_get_hl(0, { name = "HaliMissing", link = true })
      assert.is_equal("Comment", hl.link)
    end)

    it("does not dim a Resource that exists", function()
      local _, highlights = entry.parts(H.by_title(open_config(), "notes"))
      for _, highlight in ipairs(highlights) do
        assert.not_equal("HaliMissing", highlight[2])
      end
    end)
  end)

  describe("home-relative paths", function()
    it("replaces the home directory with ~", function()
      assert.is_equal("~/files/notes.txt", entry.home_relative("/TMP/files/notes.txt"))
    end)

    it("leaves a path outside home alone", function()
      assert.is_equal("/fixtures/tags/dog.txt", entry.home_relative("/fixtures/tags/dog.txt"))
    end)

    it("does not mistake a sibling directory that starts with the home name", function()
      assert.is_equal("/TMPX/files/notes.txt", entry.home_relative("/TMPX/files/notes.txt"))
    end)

    it("copes with a trailing slash on HOME", function()
      vim.env.HOME = "/TMP/"
      assert.is_equal("~/files/a.txt", entry.home_relative("/TMP/files/a.txt"))
    end)

    it("leaves every path alone when HOME is the root directory", function()
      vim.env.HOME = "/"
      assert.is_equal("/files/a.txt", entry.home_relative("/files/a.txt"))
    end)

    it("leaves paths alone when HOME is unset or empty", function()
      for _, home in ipairs({ "", vim.NIL }) do
        vim.env.HOME = home ~= vim.NIL and home or nil
        assert.is_equal("/TMP/files/a.txt", entry.home_relative("/TMP/files/a.txt"))
      end
    end)

    it("maps HOME itself to ~", function()
      assert.is_equal("~", entry.home_relative("/TMP"))
    end)

    it("shows the home-relative path in the line", function()
      local text = entry.parts(H.by_title(open_config(), "notes"))
      assert.is_truthy(at(text, "~/files/notes.txt"))
      assert.is_nil(at(text, "/TMP/files"))
    end)
  end)

  describe("the line", function()
    local dog_plant = function()
      return H.by_title(H.records("cli_find__find_tag_json"), "dog plant doc")
    end

    it("runs title, Types, #tags, path, marker, in that order", function()
      local text = entry.parts(dog_plant())
      local title = at(text, "dog plant doc")
      local no_types = at(text, "—")
      local dog = at(text, "#dog")
      local plant = at(text, "#plant")
      local path = at(text, "/fixtures/tags/dog-plant.txt")
      local marker = at(text, "[missing]")
      for _, needle in ipairs({
        "dog plant doc",
        "—",
        "#dog",
        "#plant",
        "/fixtures/tags/dog-plant.txt",
        "[missing]",
      }) do
        assert.is_truthy(at(text, needle), needle .. " is missing from " .. text)
      end
      assert.is_true(title < no_types and no_types < dog and dog < plant)
      assert.is_true(plant < path and path < marker)
    end)

    it("joins Types with a comma, and shows a dash for none", function()
      local typed = H.record({ title = "paper one", types = { "Paper", "Note" } })
      assert.is_truthy(at(entry.parts(typed), "Paper, Note"))
      local untyped = H.record({ title = "plain", types = {} })
      assert.is_truthy(at(entry.parts(untyped), "—"))
    end)
  end)

  describe("make", function()
    it("keeps the record unchanged as the entry value", function()
      local record = H.by_title(open_config(), "notes")
      local made = entry.make(record)
      assert.is_true(rawequal(record, made.value))
    end)

    it("displays what parts returns", function()
      local made = entry.make(H.by_title(open_config(), "notes"))
      local text = made.display(made)
      assert.is_equal((entry.parts(made.value)), text)
    end)

    it("sorts on the title, every tag id and label, and the home-relative path", function()
      local record = H.record({
        title = "Attention Is All You Need",
        path = "/TMP/papers/attention.pdf",
        tags = { { id = "ml-xyz", label = "machine learning" }, { id = "nlp", label = "language" } },
      })
      local ordinal = entry.make(record).ordinal
      for _, part in ipairs({
        "Attention Is All You Need",
        "ml-xyz",
        "machine learning",
        "nlp",
        "language",
        "~/papers/attention.pdf",
      }) do
        assert.is_truthy(at(ordinal, part), "the ordinal lacks " .. part .. ": " .. ordinal)
      end
    end)
  end)
end)
