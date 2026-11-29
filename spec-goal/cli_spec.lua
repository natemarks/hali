-- #29 goal map 2a, 2c-2f: the CLI-calling layer, seen through `:Hali find`.
local H = require("spec.helpers")

local ERROR = vim.log.levels.ERROR

--- Run `:Hali find`; the command itself must not raise (failures are notifications).
local function find_without_picker()
  assert.is_true(pcall(vim.cmd, "Hali find"))
end

describe("the CLI call", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("argv", function()
    it("is the cmd list, then find --json --limit <max_results>", function()
      H.serve({ stdout = "cli_find__find_tag_json" })
      H.setup({ cmd = { H.fake, "--flag", "two words" }, max_results = 7 })
      vim.cmd("Hali find")
      H.wait_for_picker(3)
      assert.same({ "--flag\ttwo words\tfind\t--json\t--limit\t7" }, H.argv_lines())
    end)

    it("uses a string cmd as one program, never split and never through a shell", function()
      local cwd = H.tmpdir()
      vim.api.nvim_set_current_dir(cwd)
      -- A shell would run the substitution (creating `pwned` here) and split at the spaces.
      local fake = H.spaced_fake("sp ace;$(touch pwned) `touch pwned2`")
      H.serve({ stdout = "cli_find__find_tag_json" })
      H.setup({ cmd = fake, max_results = 5000 })
      vim.cmd("Hali find")
      H.wait_for_picker(3)
      assert.same({ H.FIND_LINE }, H.argv_lines())
      assert.is_nil(vim.uv.fs_stat(cwd .. "/pwned"))
      assert.is_nil(vim.uv.fs_stat(cwd .. "/pwned2"))
    end)
  end)

  describe("a truncated page", function()
    it("warns with the shown and total counts and still opens the picker", function()
      H.serve({ stdout = "cli_find__find_json_truncated" })
      H.setup()
      vim.cmd("Hali find")
      H.wait_for_picker(1)
      local warning = H.notes_text(vim.log.levels.WARN)
      assert.matches("showing 1 of 2", warning, 1, true)
      assert.matches("max_results", warning, 1, true)
    end)
  end)

  describe("the error envelope", function()
    it("is shown with its message, fix and suggested command, which is never run", function()
      H.serve({ stderr = "cli_tag__unknown_concept_json_envelope", exit = 1 })
      H.setup()
      find_without_picker()
      local shown = H.wait_note(ERROR)
      assert.matches("no Concept matches machin learning", shown, 1, true)
      assert.matches("Use the slug or a label of an existing Concept", shown, 1, true)
      assert.matches(
        "Suggested command: hali --dry-run concept add 'machin learning'",
        shown,
        1,
        true
      )
      H.settle()
      assert.is_false(H.picker_open())
      assert.same({ H.FIND_LINE }, H.argv_lines())
    end)

    it("shows no suggested command line when it is null", function()
      H.serve({ stderr = "cli_lock__store_locked_json_envelope", exit = 3 })
      H.setup()
      find_without_picker()
      local shown = H.wait_note(ERROR)
      assert.matches("another hali process holds the store lock", shown, 1, true)
      assert.matches("Wait for the other hali process to finish", shown, 1, true)
      assert.is_nil(shown:find("Suggested command", 1, true))
      H.settle()
      assert.is_false(H.picker_open())
      assert.same({ H.FIND_LINE }, H.argv_lines())
    end)
  end)

  describe("failures without an envelope", function()
    it("shows non-JSON stderr, capped at 500 characters, with the exit code", function()
      H.serve({ stderr_text = "boom: it broke\n" .. string.rep("x", 2000) .. "ENDMARK\n", exit = 2 })
      H.setup()
      find_without_picker()
      local shown = H.wait_note(ERROR)
      assert.matches("boom: it broke", shown, 1, true)
      assert.matches("2", shown, 1, true)
      assert.is_nil(shown:find("ENDMARK", 1, true))
      assert.is_true(#shown < 800, "the message is " .. #shown .. " bytes")
      H.settle()
      assert.is_false(H.picker_open())
      assert.equal("", vim.v.errmsg)
    end)

    it("reports stdout that is not JSON", function()
      H.serve({ stdout_text = "this is { not json\n" })
      H.setup()
      find_without_picker()
      H.wait_note(ERROR)
      H.settle()
      assert.is_false(H.picker_open())
      assert.equal("", vim.v.errmsg)
    end)

    it("reports a program that does not exist", function()
      H.setup({ cmd = "/nonexistent/dir/hali" })
      find_without_picker()
      H.wait_note(ERROR)
      H.settle()
      assert.is_false(H.picker_open())
      assert.equal("", vim.v.errmsg)
    end)

    it("reports a timeout", function()
      H.serve({ stdout = "cli_find__find_tag_json", sleep = 2 })
      H.setup()
      require("hali.cli").timeout_ms = 200
      find_without_picker()
      H.wait_note(ERROR, 5000)
      H.settle()
      assert.is_false(H.picker_open())
      assert.equal("", vim.v.errmsg)
    end)
  end)

  describe("no results", function()
    it("gives an information message and no picker", function()
      H.serve({ stdout = "cli_find__find_json_empty" })
      H.setup()
      assert.is_true(pcall(vim.cmd, "Hali find"))
      H.wait_note(vim.log.levels.INFO)
      H.settle()
      assert.is_false(H.picker_open())
      assert.same({ H.FIND_LINE }, H.argv_lines())
    end)
  end)

  describe("the shape of error text (security A8, reviewer 7)", function()
    --- True when `text` is well-formed UTF-8 (LuaJIT has no utf8 library).
    local function valid_utf8(text)
      local i, n = 1, #text
      while i <= n do
        local b = text:byte(i)
        local len = (b < 0x80 and 1)
          or (b >= 0xC2 and b < 0xE0 and 2)
          or (b >= 0xE0 and b < 0xF0 and 3)
          or (b >= 0xF0 and b < 0xF5 and 4)
          or nil
        if len == nil or i + len - 1 > n then
          return false
        end
        for j = i + 1, i + len - 1 do
          local c = text:byte(j)
          if c < 0x80 or c > 0xBF then
            return false
          end
        end
        i = i + len
      end
      return true
    end

    local function count(text, needle)
      local _, n = text:gsub(needle, "")
      return n
    end

    local function envelope(error_fields)
      return vim.json.encode({
        schema_version = 1,
        error = vim.tbl_extend("force", { rule = "SOME_RULE", message = "short" }, error_fields),
      })
    end

    it("caps raw stderr on a character boundary, leaving valid UTF-8", function()
      -- 1 + 600 bytes: byte 500 falls in the middle of an é.
      H.serve({ stderr_text = "x" .. string.rep("é", 300) .. "\n", exit = 2 })
      H.setup()
      find_without_picker()
      local shown = H.wait_note(ERROR)
      assert.is_true(valid_utf8(shown), "the message is cut inside a character")
      local kept = count(shown, "é")
      assert.is_true(kept >= 240 and kept <= 250, "kept " .. kept .. " of 300 é")
    end)

    it("gives a message without trailing whitespace for empty or blank stderr", function()
      for _, stderr in ipairs({ "", "  \n\n" }) do
        H.reset()
        H.serve({ stderr_text = stderr, exit = 2 })
        H.setup()
        find_without_picker()
        local shown = H.wait_note(ERROR)
        assert.matches("2", shown, 1, true)
        assert.is_nil(shown:find("%s$"), vim.inspect(shown))
      end
    end)

    for _, field in ipairs({ "message", "suggested_fix", "suggested_command" }) do
      it("caps the envelope's " .. field .. " at 500 characters, with an ellipsis", function()
        local long = string.rep("é", 600)
        H.serve({ stderr_text = envelope({ [field] = long }) .. "\n", exit = 1 })
        H.setup()
        find_without_picker()
        local shown = H.wait_note(ERROR)
        assert.is_true(valid_utf8(shown), "cut inside a character")
        assert.is_true(count(shown, "é") <= 500, count(shown, "é") .. " é kept")
        assert.is_true(count(shown, "é") >= 490, count(shown, "é") .. " é kept")
        assert.matches("…", shown, 1, true)
      end)
    end

    it("leaves a short envelope alone, without an ellipsis", function()
      H.serve({ stderr_text = envelope({ suggested_fix = "do it" }) .. "\n", exit = 1 })
      H.setup()
      find_without_picker()
      local shown = H.wait_note(ERROR)
      assert.matches("do it", shown, 1, true)
      assert.is_nil(shown:find("…", 1, true))
    end)
  end)
end)
