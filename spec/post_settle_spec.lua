-- #30 post-settle hardening (security re-check): other shells' quoting, byte-bounded truncation,
-- bounded card work, relation line caps, and a NUL in a path given to `hali.open`.
local H = require("spec.helpers")

local UNKNOWN = "cli_resource__show_unknown_resource_json_envelope"
local INFO, WARN = vim.log.levels.INFO, vim.log.levels.WARN

local function edit(path)
  H.write(path, "hello\n")
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_buf_get_name(0)
end

describe("post-settle hardening", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("S1: a path that other shells read differently", function()
    local function not_cataloged(name)
      local path = edit(H.tmpdir() .. "/" .. name)
      H.route({ sub = "show", ref = path, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      return path, H.wait_note(INFO, 3000)
    end

    local names = {
      { "an exclamation mark", "a!b.txt" },
      { "U+2018", "a\u{2018}b.txt" },
      { "U+2019", "a\u{2019}b.txt" },
      { "U+201A", "a\u{201a}b.txt" },
      { "U+201B", "a\u{201b}b.txt" },
    }
    for _, case in ipairs(names) do
      it("gives no hali add command for " .. case[1], function()
        local path, shown = not_cataloged(case[2])
        assert.matches("is not cataloged", shown, 1, true)
        assert.is_nil(shown:find("hali add", 1, true), shown)
        assert.matches("by hand", shown, 1, true)
        assert.same({ H.show_line(path) }, H.argv_lines())
      end)
    end

    it("still round-trips a path with only an apostrophe through POSIX quoting", function()
      local path, shown = not_cataloged("it's.txt")
      local quoted = shown:match("\nhali add (.+)$")
      assert.is_truthy(quoted, shown)
      local done = vim.system({ "sh", "-c", "printf %s " .. quoted }):wait()
      assert.equal(path, done.stdout)
    end)

    it("says the command is for a POSIX shell", function()
      local _, shown = not_cataloged("notes.txt")
      assert.matches("Catalog it with (POSIX shell):\nhali add ", shown, 1, true)
    end)
  end)

  describe("S3: truncate is bounded by bytes too", function()
    local text = require("hali.text")

    it("does not let continuation bytes bypass the cap", function()
      local s = "A" .. ("\128"):rep(1e4)
      local cut = text.truncate(s, 500)
      assert.is_true(#cut <= 2000, #cut)
      assert.equal("…", cut:sub(-3))
    end)

    it("still cuts valid text by characters", function()
      assert.equal("ab…", text.truncate("abcdef", 3))
      assert.equal("abc", text.truncate("abc", 3))
      assert.equal("éé…", text.truncate("éééé", 3))
      assert.equal("日日日", text.truncate("日日日", 3))
    end)

    it("keeps card.render of a huge title fast", function()
      local card = require("hali.card")
      local started = vim.uv.hrtime()
      local lines = card.render({ title = "A" .. ("\128"):rep(16000), missing = true })
      local ms = (vim.uv.hrtime() - started) / 1e6
      assert.is_true(ms < 100, ms)
      assert.is_true(#lines[1] < 1000, #lines[1])
    end)
  end)

  describe("S4: relation lines are capped", function()
    local function relation_line(other)
      local resource = H.show_resource(H.record({}), {
        relations = {
          { direction = "out", relation = "dcterms:relation", resource = other },
        },
      })
      local lines = require("hali.card").render(resource)
      for _, line in ipairs(lines) do
        if line:find("^  %->") then
          return line
        end
      end
      error(table.concat(lines, "\n"))
    end

    it("cuts the title and the path at 120 characters", function()
      local line = relation_line({
        title = ("t"):rep(500),
        path = "/" .. ("p"):rep(500),
        missing = false,
      })
      assert.is_true(vim.fn.strchars(line) < 120 * 2 + 40, vim.fn.strchars(line))
      assert.equal(2, select(2, line:gsub("…", "")))
    end)

    it("keeps [missing] within the first 140 columns", function()
      local line = relation_line({
        title = ("t"):rep(500),
        path = "/" .. ("p"):rep(500),
        missing = true,
      })
      local at = line:find("[missing]", 1, true)
      assert.is_truthy(at, line)
      assert.is_true(vim.fn.strdisplaywidth(line:sub(1, at - 1)) + 9 <= 140, line)
    end)
  end)

  describe("S5: a NUL in a path given to open", function()
    for _, how in ipairs({ "edit", "split", "vsplit", "tab", "system", "yank" }) do
      it("refuses it for " .. how, function()
        local open = require("hali.open")
        local before = vim.api.nvim_get_current_buf()
        local bufs = #vim.api.nvim_list_bufs()
        vim.fn.setreg(vim.v.register, "keep")
        assert.is_true(pcall(open.run, H.record({ path = "/tmp/a\0b" }), how))
        assert.is_not.equal("", H.notes_text(WARN))
        assert.same({}, H.ui_open_calls())
        assert.equal("keep", vim.fn.getreg(vim.v.register))
        assert.equal(before, vim.api.nvim_get_current_buf())
        assert.equal(bufs, #vim.api.nvim_list_bufs())
      end)
    end
  end)
end)
