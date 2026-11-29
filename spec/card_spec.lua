-- #30 goal map 2a-2h: the metadata card (`hali.card`) and the sanitiser (`hali.text`).
--
-- The shapes these specs assume:
--   card.render(resource, opts) -> lines, highlights
--     lines       list of strings, none holding "\n"
--     highlights  list of { line = <0-based>, col_start = <byte, 0-based>, col_end = <byte,
--                 exclusive>, group = <name> }
--     opts        { pending = bool, error = string, note = string }
--   card.apply(bufnr, lines, highlights): replaces the buffer's lines and its card highlights
local H = require("spec.helpers")

local SHOW = "cli_resource__show_json"
local STALE = "cli_resource__show_json_stale"
local README = "cli_open__show_readme_json"
local RELATIONS = "cli_relation__show_relations_json"

local function card()
  return require("hali.card")
end

local function text()
  return require("hali.text")
end

local function ch(codepoint)
  return vim.fn.nr2char(codepoint)
end

--- What a highlight covers.
local function covered(lines, hl)
  return lines[hl.line + 1]:sub(hl.col_start + 1, hl.col_end)
end

--- Whether a highlight of `group` on line `line` (0-based; any when nil) covers `text_`.
local function has_hl(lines, highlights, group, text_, line)
  for _, hl in ipairs(highlights) do
    if
      hl.group == group
      and (line == nil or hl.line == line)
      and vim.trim(covered(lines, hl)) == text_
    then
      return true
    end
  end
  return false
end

--- Every highlight lies inside the lines, and no line holds a newline.
local function assert_well_formed(lines, highlights)
  assert.is_true(#lines > 0)
  for _, line in ipairs(lines) do
    assert.is_nil(line:find("\n", 1, true), "a line holds a newline: " .. vim.inspect(line))
  end
  for _, hl in ipairs(highlights) do
    assert.equal("string", type(hl.group), vim.inspect(hl))
    assert.is_true(hl.line >= 0 and hl.line < #lines, vim.inspect(hl))
    assert.is_true(hl.col_start >= 0, vim.inspect(hl))
    assert.is_true(hl.col_end > hl.col_start, vim.inspect(hl))
    assert.is_true(hl.col_end <= #lines[hl.line + 1], vim.inspect(hl))
  end
end

local function index_of(lines, wanted)
  for i, line in ipairs(lines) do
    if line == wanted then
      return i
    end
  end
  return nil
end

--- `label`, `value` of an indented catalog line such as `  Id          0192...`.
local function row(line)
  local label, value = line:match("^%s*(%a+)%s+(.-)%s*$")
  return label, value
end

local function render(resource, opts)
  local lines, highlights = card().render(resource, opts)
  assert_well_formed(lines, highlights)
  return lines, highlights
end

local function related(i, fields)
  return {
    direction = "out",
    relation = "dcterms:relation",
    resource = H.record(vim.tbl_extend("force", {
      id = string.format("0192f0c4-0000-7000-8000-%012d", i),
      title = "rel" .. i,
      path = "/data/rel" .. i .. ".txt",
    }, fields or {})),
  }
end

describe("hali.card", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("an editable, present Resource (2a)", function()
    local lines, highlights

    before_each(function()
      lines, highlights = render(H.snap_json(SHOW).resource)
    end)

    it("lays the fields out in order, each label padded to 12 columns", function()
      assert.same({
        "notes",
        "Types       —",
        "Tags        —",
        "Media type  text/plain",
        "Size        6 B",
        "Modified    2026-10-20T14:02:11Z",
        "Path        /TMP/files/notes.txt",
        "Id          018bcfe5-6801-710a-adec-89025cc1beeb",
        "",
        "Relations   none",
        "",
        "Catalog record",
      }, vim.list_slice(lines, 1, 12))
    end)

    it("ends with the catalog record: Id, Issued, Modified, Attributed (the name)", function()
      assert.equal(16, #lines)
      local expected = {
        { "Id", "018bcfe5-6802-7893-a2ee-fb32555e71c1" },
        { "Issued", "2026-10-24T09:30:00Z" },
        { "Modified", "2026-10-24T09:30:00Z" },
        { "Attributed", "user" },
      }
      for i, want in ipairs(expected) do
        local line = lines[12 + i]
        assert.matches("^%s+%a", line)
        local label, value = row(line)
        assert.same(want, { label, value })
      end
    end)

    it("shows no marker and no hint", function()
      assert.is_nil(table.concat(lines, "\n"):find("[missing]", 1, true))
      assert.is_nil(table.concat(lines, "\n"):find("[stale]", 1, true))
      assert.is_nil(table.concat(lines, "\n"):find("Missing:", 1, true))
      assert.is_nil(table.concat(lines, "\n"):find("Stale:", 1, true))
    end)

    it("highlights the title with HaliCardTitle and each label with HaliCardLabel", function()
      assert.is_true(has_hl(lines, highlights, "HaliCardTitle", "notes", 0))
      for i, label in ipairs({ "Types", "Tags", "Media type", "Size", "Modified", "Path", "Id" }) do
        assert.is_true(
          has_hl(lines, highlights, "HaliCardLabel", label, i),
          "no HaliCardLabel on " .. label
        )
      end
      for _, hl in ipairs(highlights) do
        if hl.group == "HaliCardLabel" and hl.line >= 1 and hl.line <= 7 then
          assert.equal(0, hl.col_start)
        end
      end
    end)
  end)

  describe("a Missing Resource (2b)", function()
    local lines, highlights

    before_each(function()
      lines, highlights = render(H.snap_json(RELATIONS).resource)
    end)

    it("marks the title [missing] with HaliMissing and gives the relink hint", function()
      assert.equal("r1  [missing]", lines[1])
      assert.is_true(has_hl(lines, highlights, "HaliMissing", "[missing]", 0))
      assert.is_true(has_hl(lines, highlights, "HaliCardTitle", "r1", 0))
      local hint = index_of(
        lines,
        "Missing: the file is not at its recorded path. Run hali relink to find it, or hali relink <id> <new path>."
      )
      assert.is_truthy(hint, "no Missing hint in:\n" .. table.concat(lines, "\n"))
      assert.is_true(hint > 1 and hint < index_of(lines, "Types       Note"))
    end)

    it("lists the Types", function()
      assert.is_truthy(index_of(lines, "Types       Note"))
      assert.is_truthy(index_of(lines, "Tags        —"))
    end)

    it("lists every relation in the CLI's order, with its arrow, id, title and path", function()
      local at = index_of(lines, "Relations (4)")
      assert.is_truthy(at, table.concat(lines, "\n"))
      assert.same({
        "  -> dcterms:isPartOf  r2  /fixtures/relations/r2.txt  [missing]",
        "  <- annotates  r3  /fixtures/relations/r3.txt  [missing]",
        "  <- dcterms:relation  r3  /fixtures/relations/r3.txt  [missing]",
        "  <- prov:wasDerivedFrom  r4  /fixtures/relations/r4.txt  [missing]",
      }, vim.list_slice(lines, at + 1, at + 4))
      assert.equal("", lines[at - 1])
      assert.equal("", lines[at + 5])
    end)

    it("shows a dash for a catalog record nobody is attributed to", function()
      local at = index_of(lines, "Catalog record")
      assert.is_truthy(at)
      local label, value = row(lines[at + 1])
      assert.same({ "Id", "0192f0c4-0000-7000-8000-000000000711" }, { label, value })
      label, value = row(lines[#lines])
      assert.same({ "Attributed", "—" }, { label, value })
    end)
  end)

  describe("a Stale Resource (2c)", function()
    it("marks the title [stale] with HaliStale and gives the refresh hint", function()
      local lines, highlights = render(H.snap_json(STALE).resource)
      assert.equal("notes  [stale]", lines[1])
      assert.is_true(has_hl(lines, highlights, "HaliStale", "[stale]", 0))
      local hint = index_of(
        lines,
        "Stale: the file changed since hali recorded it. Run hali refresh <id> to record it again."
      )
      assert.is_truthy(hint, table.concat(lines, "\n"))
      assert.is_true(hint > 1 and hint < index_of(lines, "Types       —"))
      assert.is_nil(table.concat(lines, "\n"):find("[missing]", 1, true))
    end)
  end)

  describe("a Resource that opens externally (2d)", function()
    it("says so on the Media type line", function()
      local lines = render(H.snap_json(README).resource)
      assert.equal("README", lines[1])
      assert.is_truthy(
        index_of(lines, "Media type  text/markdown  ↗ opens with the system opener"),
        table.concat(lines, "\n")
      )
    end)
  end)

  describe("the edges (2e)", function()
    it("shows Catalog record  — when there is none", function()
      local lines = render(H.show_resource(H.record(), { catalog_record = vim.NIL }))
      assert.is_truthy(index_of(lines, "Catalog record  —"), table.concat(lines, "\n"))
      assert.is_nil(table.concat(lines, "\n"):find("Issued", 1, true))
    end)

    it("shows a dash for each null catalog field, and the id for a null name", function()
      local lines = render(H.show_resource(H.record(), {
        catalog_record = {
          id = "0192f0c4-0000-7000-8000-0000000000cc",
          issued = vim.NIL,
          modified = vim.NIL,
          attributed_to = { id = "0192f0c4-0000-7000-8000-0000000000dd", name = vim.NIL },
        },
      }))
      local at = index_of(lines, "Catalog record")
      assert.same({ "Issued", "—" }, { row(lines[at + 2]) })
      assert.same({ "Modified", "—" }, { row(lines[at + 3]) })
      assert.same({ "Attributed", "0192f0c4-0000-7000-8000-0000000000dd" }, { row(lines[at + 4]) })
    end)

    it("shows 50 relations and then how many more", function()
      for _, count in ipairs({ 50, 51, 60 }) do
        local relations = {}
        for i = 1, count do
          table.insert(relations, related(i))
        end
        local lines = render(H.show_resource(H.record(), { relations = relations }))
        local at = index_of(lines, "Relations (" .. count .. ")")
        assert.is_truthy(at, "Relations (" .. count .. ")")
        local shown = 0
        for _, line in ipairs(lines) do
          if line:match("^  %-> ") then
            shown = shown + 1
          end
        end
        assert.equal(math.min(count, 50), shown)
        assert.matches("^  %-> dcterms:relation  rel50  /data/rel50%.txt$", lines[at + 50])
        if count > 50 then
          assert.equal("  … and " .. (count - 50) .. " more", lines[at + 51])
        else
          assert.equal("", lines[at + 51])
        end
      end
    end)

    it("writes a size in B, KiB, MiB and GiB, with the byte count after the unit", function()
      for _, case in ipairs({
        { 6, "Size        6 B" },
        { 1023, "Size        1023 B" },
        { 1024, "Size        1.0 KiB (1024 B)" },
        { 482113, "Size        470.8 KiB (482113 B)" },
        { 1572864, "Size        1.5 MiB (1572864 B)" },
        { 5368709120, "Size        5.0 GiB (5368709120 B)" },
      }) do
        local lines = render(H.show_resource(H.record({ byte_size = case[1] })))
        assert.is_truthy(index_of(lines, case[2]), case[2] .. " in:\n" .. table.concat(lines, "\n"))
      end
    end)

    it(
      "joins Types with commas and shows a Tag's label only when it differs from its id",
      function()
        local lines = render(H.show_resource(H.record({
          types = { "Note", "Paper" },
          tags = { { id = "dog", label = "Dog Breed" }, { id = "plant", label = "plant" } },
        })))
        assert.is_truthy(index_of(lines, "Types       Note, Paper"))
        local tags
        for _, line in ipairs(lines) do
          if vim.startswith(line, "Tags        ") then
            tags = line
          end
        end
        assert.is_truthy(tags, table.concat(lines, "\n"))
        assert.is_truthy(tags:find("#dog (Dog Breed)", 1, true), tags)
        assert.is_truthy(tags:find("#plant", 1, true), tags)
        assert.is_nil(tags:find("#plant (", 1, true), tags)
      end
    )

    it("writes a related path relative to the home directory, and Path in full", function()
      vim.env.HOME = "/fixtures/relations"
      local lines = render(H.snap_json(RELATIONS).resource)
      assert.is_truthy(index_of(lines, "Path        /fixtures/relations/r1.txt"))
      assert.is_truthy(index_of(lines, "  -> dcterms:isPartOf  r2  ~/r2.txt  [missing]"))
    end)
  end)

  describe("untrusted text (2f)", function()
    local BAD = "a\nb"
      .. ch(27)
      .. "[31mc"
      .. ch(0x202e)
      .. "d"
      .. ch(0x2028)
      .. "e"
      .. ch(0x200b)
      .. "f"
      .. ch(127)
      .. "g"
      .. ch(0x85)
      .. "h"
    local ESCAPED = "a\\u{a}b\\u{1b}[31mc\\u{202e}d\\u{2028}e\\u{200b}f\\u{7f}g\\u{85}h"
    local RAW = { "\n", "\27", "\127", ch(0x202e), ch(0x2028), ch(0x200b), ch(0x85) }

    local function hostile()
      return H.show_resource(
        H.record({
          title = BAD,
          path = "/tmp/" .. BAD,
          media_type = BAD,
          types = { BAD },
          tags = { { id = BAD, label = BAD .. "!" } },
        }),
        {
          relations = { related(1, { title = BAD, path = "/tmp/" .. BAD }) },
          catalog_record = {
            id = BAD,
            issued = BAD,
            modified = BAD,
            attributed_to = { id = BAD, name = BAD },
          },
        }
      )
    end

    it("escapes each control, separator, bidi and invisible character in every field", function()
      local lines = render(hostile())
      local joined = table.concat(lines, "\n")
      for _, raw in ipairs(RAW) do
        if raw ~= "\n" then
          assert.is_nil(joined:find(raw, 1, true), "a raw " .. vim.inspect(raw) .. " is left")
        end
      end
      assert.equal(ESCAPED, lines[1])
      local function count(needle)
        local n = 0
        for _ in joined:gmatch((needle:gsub("%p", "%%%0"))) do
          n = n + 1
        end
        return n
      end
      -- title, Types, Tags (id), Media type, Path, relation (title, path), catalog id,
      -- issued, modified, attributed: every one of them is escaped. The tag label shares the
      -- capped Tags line with the id, so it has its own render below.
      assert.is_true(count(ESCAPED) >= 11, "escaped text found " .. count(ESCAPED) .. " times")
      -- the line break inside the path did not split the line
      assert.is_truthy(joined:find("Path        /tmp/" .. ESCAPED, 1, true))
    end)

    it("escapes a hostile tag label on a Tags line of its own", function()
      local lines = render(H.show_resource(H.record({ tags = { { id = "t", label = BAD } } })))
      local joined = table.concat(lines, "\n")
      for _, raw in ipairs(RAW) do
        if raw ~= "\n" then
          assert.is_nil(joined:find(raw, 1, true), "a raw " .. vim.inspect(raw) .. " is left")
        end
      end
      assert.is_truthy(joined:find("#t (" .. ESCAPED .. ")", 1, true))
    end)

    it("draws the hostile card in a buffer without error", function()
      local lines, highlights = render(hostile())
      local buf = vim.api.nvim_create_buf(false, true)
      assert.is_true(pcall(card().apply, buf, lines, highlights))
      assert.same(lines, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    end)

    it("keeps ZWJ and ZWNJ, which scripts need", function()
      local title = "a" .. ch(0x200d) .. "b" .. ch(0x200c) .. "c"
      local lines = render(H.show_resource(H.record({ title = title })))
      assert.equal(title, lines[1])
    end)

    it("escapes the tab, the BOM, the bidi mark and the tag characters too", function()
      for _, case in ipairs({
        { 9, "9" },
        { 0x1f, "1f" },
        { 0x9f, "9f" },
        { 0xad, "ad" },
        { 0x61c, "61c" },
        { 0x180e, "180e" },
        { 0x2029, "2029" },
        { 0x2066, "2066" },
        { 0xfeff, "feff" },
        { 0xfff9, "fff9" },
        { 0xe0001, "e0001" },
      }) do
        assert.equal(
          "x\\u{" .. case[2] .. "}y",
          text().sanitize("x" .. ch(case[1]) .. "y"),
          "U+" .. case[2]
        )
      end
    end)

    it("escapes a NUL byte", function()
      assert.equal("x\\u{0}y", text().sanitize("x\0y"))
    end)

    it("leaves ordinary text alone and shows anything that is not a string as a dash", function()
      assert.equal("plain é ü 日本語 ~/x", text().sanitize("plain é ü 日本語 ~/x"))
      assert.equal("—", text().sanitize(vim.NIL))
      assert.equal("—", text().sanitize(nil))
      assert.equal("—", text().sanitize(5))
      assert.equal("—", text().sanitize({}))
      assert.equal("", text().sanitize(""))
    end)

    it("quotes a shell word: bare when it is plain, else in single quotes", function()
      local quote = text().shell_quote
      assert.equal("/tmp/x-y_z.0/file.txt", quote("/tmp/x-y_z.0/file.txt"))
      assert.equal("'/tmp/a b.txt'", quote("/tmp/a b.txt"))
      assert.equal([['/tmp/a b'\''s.txt']], quote("/tmp/a b's.txt"))
      assert.equal("'$HOME/`x`;y'", quote("$HOME/`x`;y"))
      assert.equal("''", quote(""))
    end)
  end)

  describe("while loading, a note, an error (2g, 2h)", function()
    it("draws a find record with loading… for the relations and the catalog record", function()
      local lines = render(H.record({ title = "example" }), { pending = true })
      assert.equal("example", lines[1])
      assert.is_truthy(index_of(lines, "Relations   loading…"), table.concat(lines, "\n"))
      assert.is_truthy(index_of(lines, "Catalog record  loading…"), table.concat(lines, "\n"))
      assert.is_truthy(index_of(lines, "Path        /TMP/files/example.txt"))
      assert.is_nil(table.concat(lines, "\n"):find("Relations   none", 1, true))
    end)

    it("makes a note the first line, ahead of the title", function()
      local lines = render(H.show_resource(H.record()), { note = "Not previewed: binary content" })
      assert.equal("Not previewed: binary content", lines[1])
      assert.equal("example", lines[2])
    end)

    it("draws an error inline with HaliCardError, in place of loading…", function()
      local lines, highlights = render(H.record(), {
        pending = true,
        error = "hali: no cataloged Resource matches /x\nGive the path of a cataloged file.",
      })
      local joined = table.concat(lines, "\n")
      assert.is_truthy(joined:find("unavailable", 1, true), joined)
      assert.is_truthy(joined:find("no cataloged Resource matches /x", 1, true), joined)
      assert.is_truthy(joined:find("Give the path of a cataloged file.", 1, true), joined)
      assert.is_nil(joined:find("loading…", 1, true))
      local flagged = false
      for _, hl in ipairs(highlights) do
        flagged = flagged or hl.group == "HaliCardError"
      end
      assert.is_true(flagged, "no HaliCardError highlight")
    end)

    it("sanitises the note and the error", function()
      local lines = render(H.record(), {
        note = "Not previewed: cannot be read: bad" .. ch(0x202e) .. "x",
        error = "boom" .. ch(27) .. "[31m" .. "\nnext",
      })
      local joined = table.concat(lines, "\n")
      assert.is_nil(joined:find(ch(0x202e), 1, true))
      assert.is_nil(joined:find("\27", 1, true))
    end)
  end)

  describe("apply", function()
    it("replaces the lines and the highlights, so a redraw leaves nothing behind", function()
      local buf = vim.api.nvim_create_buf(false, true)
      local pending_lines, pending_hls = render(H.record(), { pending = true })
      card().apply(buf, pending_lines, pending_hls)
      assert.same(pending_lines, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      assert.is_true(H.buffer_groups(buf).HaliCardTitle)

      local lines, highlights = render(H.snap_json(RELATIONS).resource)
      card().apply(buf, lines, highlights)
      assert.same(lines, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      local marks = vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })
      local count = 0
      for _, mark in ipairs(marks) do
        if mark[4].hl_group then
          count = count + 1
        end
      end
      assert.equal(#highlights, count)
      assert.is_true(H.buffer_groups(buf).HaliMissing)
    end)

    it("defines the highlight groups, linked to the stock groups", function()
      card()
      for group, target in pairs({
        HaliCardTitle = "Title",
        HaliCardLabel = "Label",
        HaliStale = "WarningMsg",
        HaliCardError = "ErrorMsg",
        HaliMissing = "Comment",
      }) do
        local hl = vim.api.nvim_get_hl(0, { name = group, link = true })
        assert.equal(target, hl.link, group)
      end
    end)
  end)
end)
