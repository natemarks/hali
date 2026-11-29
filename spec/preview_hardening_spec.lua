-- #30 goal map 11, 12, 13, 14, 15, 16, 17: review and security findings on the find picker's
-- preview (`lua/hali/preview.lua`), seen through `:Hali find` on a 200x50 screen: a NUL in an
-- envelope or a path, a long title, the open flags, the 256 KiB boundary, killing the `show`
-- process, and an answer that arrives after the selection moved on.
local H = require("spec.helpers")

local CAP = 256 * 1024
local MARKER = "… preview stops at 256 KiB"

local NUL_ENVELOPE = '{"schema_version":1,"error":{"rule":"STORE_LOCKED","message":"a\\u0000b",'
  .. '"details":{},"suggested_fix":null,"suggested_command":null}}\n'

local restore_stubs = {}
local next_id = 0

local function new_id()
  next_id = next_id + 1
  return string.format("0192f0c4-0000-7000-8000-0000000c%04d", next_id)
end

local function file_record(path, fields)
  return H.record(vim.tbl_extend("force", {
    id = new_id(),
    path = path,
    title = "doc",
    editable = true,
  }, fields or {}))
end

--- A record that opens externally, so its preview is the card.
local function card_record(title, fields)
  return H.record(vim.tbl_extend("force", {
    id = new_id(),
    path = "/TMP/files/" .. title .. ".pdf",
    title = title,
    media_type = "application/pdf",
    editable = false,
  }, fields or {}))
end

--- Answer `show <record.id>` with a card whose attributed name is `agent`.
local function route_show(record, agent, extra)
  local fields = vim.tbl_extend("force", {
    catalog_record = {
      id = "0192f0c4-0000-7000-8000-0000000000cc",
      issued = "2026-10-24T09:30:00Z",
      modified = "2026-10-24T09:30:00Z",
      attributed_to = { id = "0192f0c4-0000-7000-8000-0000000000dd", name = agent or "Tester" },
    },
  }, extra and extra.fields or {})
  H.route(vim.tbl_extend("force", {
    sub = "show",
    ref = record.id,
    resource = H.show_resource(record, fields),
  }, extra and extra.route or {}))
end

local function open(records)
  H.serve({ records = records })
  vim.cmd("Hali find")
  return H.wait_for_picker(#records)
end

local function count(lines, wanted)
  local n = 0
  for _, line in ipairs(lines) do
    if line == wanted then
      n = n + 1
    end
  end
  return n
end

--- Replace `vim.uv[name]`; the original comes back after the spec.
local function stub(name, replacement)
  local original = vim.uv[name]
  table.insert(restore_stubs, function()
    vim.uv[name] = original
  end)
  vim.uv[name] = replacement
  return original
end

local function text_of(lines)
  return table.concat(lines, "\n")
end

describe("the find picker's preview, hardened", function()
  before_each(function()
    H.reset()
    H.wide()
    H.setup()
    next_id = 0
  end)
  after_each(function()
    for i = #restore_stubs, 1, -1 do
      restore_stubs[i]()
    end
    restore_stubs = {}
    H.cleanup()
  end)

  describe("a NUL in an envelope field (11)", function()
    it("draws the sanitised error inline, and a later reselect asks again", function()
      local a, b = card_record("alpha"), card_record("beta")
      H.route({ sub = "show", ref = a.id, stderr_text = NUL_ENVELOPE, exit = 1 })
      route_show(b, "Agent-B")
      local picker = open({ a, b })
      H.select(picker, a.id)
      local lines = H.wait_preview(picker, "unavailable")
      assert.matches("a\\u{0}b", text_of(lines), 1, true)
      H.select(picker, b.id)
      H.wait_preview(picker, "Agent-B")
      H.select(picker, a.id)
      H.wait_preview(picker, "a\\u{0}b")
      H.settle(200)
      assert.equal(2, count(H.argv_lines(), H.show_line(a.id)), vim.inspect(H.argv_lines()))
      assert.equal("", H.notes_text(vim.log.levels.ERROR))
      assert.equal("", vim.v.errmsg)
    end)
  end)

  describe("a NUL in a path (12)", function()
    it("is not previewed, and the file before the NUL is not read", function()
      local dir = H.tmpdir()
      local secret = H.write(dir .. "/sec", "SECRET\n")
      local record = file_record(secret .. "\0.md")
      route_show(record, "Tester")
      local picker = open({ record })
      local lines = H.wait_preview(picker, "Not previewed:", { never = "SECRET" })
      assert.matches("^Not previewed: ", lines[1])
      H.settle(200)
      assert.is_nil(text_of(H.preview_lines(picker)):find("SECRET", 1, true))
    end)
  end)

  describe("a long title (13)", function()
    for marker, field in pairs({ ["[missing]"] = "missing", ["[stale]"] = "stale" }) do
      it("keeps " .. marker .. " on screen", function()
        local record = card_record(string.rep("x", 200), { [field] = true })
        route_show(record, "Tester", { fields = { [field] = true } })
        local picker = open({ record })
        local lines = H.wait_preview(picker, "Attributed")
        local at = lines[1]:find(marker, 1, true)
        assert.is_truthy(at, lines[1])
        assert.is_true(vim.fn.strdisplaywidth(lines[1]:sub(1, at - 1)) < 140, lines[1])
        assert.is_true(vim.fn.strchars(lines[1]) < 200, lines[1])
      end)
    end
  end)

  describe("how the file is opened (14)", function()
    it("never makes it the controlling terminal and never blocks on it", function()
      local file = assert(io.open(H.root .. "/lua/hali/preview.lua", "rb"))
      local source = file:read("*a")
      file:close()
      assert.is_truthy(source:find("O_NOCTTY", 1, true), "preview.lua does not open with O_NOCTTY")
      assert.is_truthy(source:find("O_NONBLOCK", 1, true), "preview.lua lost O_NONBLOCK")
    end)
  end)

  describe("the 256 KiB boundary (15)", function()
    local function preview(content)
      local path = H.write(H.tmpdir() .. "/edge.txt", content)
      local picker = open({ file_record(path) })
      H.wait_preview(picker, content:sub(1, 8))
      H.settle(200)
      return H.preview_lines(picker)
    end

    local function shown_bytes(lines, n)
      local bytes = 0
      for i = 1, n do
        bytes = bytes + #lines[i] + 1
      end
      return bytes
    end

    local row = string.rep("x", 1023) .. "\n"

    it("shows a file of exactly 256 KiB whole, with no marker", function()
      local lines = preview(string.rep(row, 256))
      assert.equal(256, #lines)
      assert.equal(CAP, shown_bytes(lines, #lines))
      assert.is_nil(text_of(lines):find("preview stops", 1, true))
    end)

    it("stops a file of 256 KiB and one byte at 256 KiB, with the marker", function()
      local lines = preview(string.rep(row, 256) .. "y")
      assert.equal(257, #lines)
      assert.equal(MARKER, lines[257])
      assert.equal(CAP, shown_bytes(lines, 256))
      assert.is_nil(text_of(lines):find("y", 1, true))
    end)

    local cases = {
      { "a two-byte character", "é", 2 },
      { "a three-byte character", "€", 3 },
      { "a four-byte character", "😀", 4 },
    }
    for _, case in ipairs(cases) do
      it("cuts inside " .. case[1] .. " on a character boundary", function()
        local before = string.rep("a", CAP - (case[3] - 1))
        local lines = preview(before .. case[2] .. "tail")
        assert.same({ before, MARKER }, lines)
      end)
    end

    it("shows the marker when the file grew after its size was read", function()
      local original = stub("fs_fstat", nil)
      vim.uv.fs_fstat = function(fd, callback)
        if type(callback) ~= "function" then
          return original(fd)
        end
        return original(fd, function(err, stat)
          if stat then
            stat.size = 1024
          end
          return callback(err, stat)
        end)
      end
      local lines = preview(string.rep(row, 300))
      assert.equal(MARKER, lines[#lines])
      assert.equal(CAP, shown_bytes(lines, #lines - 1))
    end)
  end)

  describe("the show process is killed (16)", function()
    it("is left to finish when nothing moves (the marker works)", function()
      local a = card_record("alpha")
      route_show(a, "Agent-A", { route = { sleep = 1 } })
      local picker = open({ a })
      H.wait_preview(picker, "Agent-A", { timeout = 4000 })
      assert.same({ a.id }, H.done_lines())
    end)

    it("when the selection moves to another Resource", function()
      local a, b = card_record("alpha"), card_record("beta")
      route_show(a, "Agent-A", { route = { sleep = 1 } })
      route_show(b, "Agent-B")
      local picker = open({ a, b })
      H.select(picker, a.id)
      H.wait_shown(a.id)
      H.select(picker, b.id)
      H.wait_preview(picker, "Agent-B")
      H.settle(1500)
      assert.is_false(vim.tbl_contains(H.done_lines(), a.id), "show A ran to its end")
    end)

    it("when the picker is closed", function()
      local a = card_record("alpha")
      route_show(a, "Agent-A", { route = { sleep = 1 } })
      local picker = open({ a })
      H.select(picker, a.id)
      H.wait_shown(a.id)
      require("telescope.actions").close(H.picker_buf())
      H.settle(1500)
      assert.is_false(vim.tbl_contains(H.done_lines(), a.id), "show A ran to its end")
      assert.equal("", vim.v.errmsg)
    end)
  end)

  describe("a read that finishes after the selection moved on (17)", function()
    local held

    --- Hold every async `fs_read` until the spec lets it go.
    local function hold_reads()
      held = {}
      local original
      original = stub("fs_read", function(fd, size, offset, callback)
        if type(callback) ~= "function" then
          return original(fd, size, offset)
        end
        table.insert(held, { fd = fd, size = size, offset = offset, callback = callback })
      end)
      return original
    end

    local function wait_held()
      local ok = vim.wait(3000, function()
        return #held > 0
      end, 20)
      assert.is_true(ok, "the preview never started reading")
    end

    local function with_slow_a(release)
      local original = hold_reads()
      local path = H.write(H.tmpdir() .. "/a.md", "A-CONTENT\n")
      local a, b = file_record(path, { title = "alpha" }), card_record("beta")
      route_show(b, "Agent-B", { route = { sleep = 0.8 } })
      local picker = open({ a, b })
      H.select(picker, a.id)
      wait_held()
      H.select(picker, b.id)
      H.wait_shown(b.id)
      local pending = held
      held = {}
      for _, read in ipairs(pending) do
        release(original, read)
      end
      H.settle(300)
      assert.is_nil(text_of(H.preview_lines(picker)):find("Not previewed", 1, true))
      assert.is_nil(text_of(H.preview_lines(picker)):find("A-CONTENT", 1, true))
      -- B's show was not killed by A's failure: it ran to its end and was drawn.
      local ok = vim.wait(4000, function()
        return vim.tbl_contains(H.done_lines(), b.id)
      end, 20)
      assert.is_true(ok, "show B was killed")
      H.wait_preview(picker, "Agent-B")
      assert.equal("", H.notes_text(vim.log.levels.ERROR))
    end

    it("does not kill B's show or draw A's card when A's read fails", function()
      with_slow_a(function(_, read)
        read.callback("EIO: stubbed failure")
      end)
    end)

    it("does not draw A's contents when A's read succeeds", function()
      with_slow_a(function(original, read)
        original(read.fd, read.size, read.offset, read.callback)
      end)
    end)

    it("starts every picker with an empty cache", function()
      local a = card_record("alpha")
      route_show(a, "Agent-A")
      local picker = open({ a })
      H.wait_preview(picker, "Agent-A")
      H.reset_ui()
      H.wide()
      picker = open({ a })
      H.wait_preview(picker, "Agent-A")
      H.settle(200)
      assert.equal(2, count(H.argv_lines(), H.show_line(a.id)), vim.inspect(H.argv_lines()))
    end)
  end)
end)
