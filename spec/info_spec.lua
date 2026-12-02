-- #30 goal map 4a-4g: `:Hali info`, the current buffer's Resource as a read-only float.
local H = require("spec.helpers")

local SHOW = "cli_resource__show_json"
local UNKNOWN = "cli_resource__show_unknown_resource_json_envelope"
local LOCKED = "cli_lock__store_locked_json_envelope"
local RELATIONS = "cli_relation__show_relations_json"
local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

--- Open a real file in the current window; return its path as Neovim names it.
local function edit(path, text)
  H.write(path, text or "hello\n")
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_buf_get_name(0)
end

--- The border title of a float as one string.
local function title_of(win)
  local title = vim.api.nvim_win_get_config(win).title
  if type(title) == "string" then
    return title
  end
  local parts = {}
  for _, chunk in ipairs(title or {}) do
    table.insert(parts, type(chunk) == "table" and chunk[1] or chunk)
  end
  return table.concat(parts)
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe(":Hali info", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("a cataloged buffer (4a)", function()
    local path, main_win

    before_each(function()
      path = edit(H.tmpdir() .. "/notes.txt")
      main_win = vim.api.nvim_get_current_win()
    end)

    it("opens one focused, read-only float holding the card, calling show with the path", function()
      H.route({ sub = "show", ref = path, stdout = SHOW })
      vim.cmd("Hali info")
      local win, buf = H.wait_float()
      assert.equal(win, vim.api.nvim_get_current_win())
      local config = vim.api.nvim_win_get_config(win)
      assert.equal("editor", config.relative)
      assert.equal("minimal", config.style)
      assert.equal("╭", config.border[1])
      assert.equal("nofile", vim.bo[buf].buftype)
      assert.equal("wipe", vim.bo[buf].bufhidden)
      assert.is_false(vim.bo[buf].modifiable)
      assert.equal("notes", title_of(win))
      assert.same((require("hali.card").render(H.snap_json(SHOW).resource)), lines_of(buf))
      assert.same({ H.show_line(path) }, H.argv_lines())
      assert.is_true(vim.api.nvim_win_is_valid(main_win))
    end)

    it("is centred, its width the longest line plus 2 (clamped), its height the lines", function()
      H.route({ sub = "show", ref = path, stdout = SHOW })
      vim.cmd("Hali info")
      local win, buf = H.wait_float()
      local config = vim.api.nvim_win_get_config(win)
      local longest = 0
      for _, line in ipairs(lines_of(buf)) do
        longest = math.max(longest, vim.fn.strdisplaywidth(line))
      end
      local width = math.min(math.max(longest + 2, 40), math.min(100, vim.o.columns - 4))
      assert.equal(width, config.width)
      assert.equal(math.min(#lines_of(buf), vim.o.lines - 4), config.height)
      -- the window's outer size is the content plus the border
      local col = math.floor((vim.o.columns - (width + 2)) / 2)
      assert.is_true(math.abs(config.col - col) <= 2, config.col .. " vs " .. col)
    end)

    it("caps the width at 100 and the height at the screen less 4, on a big screen", function()
      H.wide()
      local relations = {}
      for i = 1, 60 do
        table.insert(relations, {
          direction = "out",
          relation = "dcterms:relation",
          resource = H.record({
            id = "0192f0c4-0000-7000-8000-" .. string.format("%012d", i),
            title = "r" .. i,
          }),
        })
      end
      local long = "/" .. string.rep("p", 300) .. "/notes.txt"
      H.route({
        sub = "show",
        ref = path,
        resource = H.show_resource(H.record({ path = long }), { relations = relations }),
      })
      vim.cmd("Hali info")
      local win = H.wait_float()
      local config = vim.api.nvim_win_get_config(win)
      assert.equal(100, config.width)
      assert.equal(46, config.height)
    end)

    it("cuts the border title at 60 characters of the sanitised title", function()
      local title = string.rep("é", 80) .. "\n"
      H.route({ sub = "show", ref = path, resource = H.show_resource(H.record({ title = title })) })
      vim.cmd("Hali info")
      local win = H.wait_float()
      local shown = title_of(win)
      assert.is_true(vim.fn.strchars(shown) <= 60, shown)
      assert.is_true(vim.fn.strchars(shown) >= 58, shown)
      assert.is_nil(shown:find("\n", 1, true))
    end)

    it("closes on q", function()
      H.route({ sub = "show", ref = path, stdout = SHOW })
      vim.cmd("Hali info")
      local win = H.wait_float()
      H.press("q")
      assert.is_false(vim.api.nvim_win_is_valid(win))
      assert.same({}, H.hali_floats())
    end)

    it("closes on <Esc>", function()
      H.route({ sub = "show", ref = path, stdout = SHOW })
      vim.cmd("Hali info")
      local win = H.wait_float()
      H.press("<Esc>")
      assert.is_false(vim.api.nvim_win_is_valid(win))
      assert.same({}, H.hali_floats())
    end)

    it("closes when the user leaves it", function()
      H.route({ sub = "show", ref = path, stdout = SHOW })
      vim.cmd("Hali info")
      local win = H.wait_float()
      vim.api.nvim_set_current_win(main_win)
      assert.is_true(vim.wait(1000, function()
        return not vim.api.nvim_win_is_valid(win)
      end, 20))
    end)

    it("is replaced by a newer one: two calls leave one float", function()
      H.route({ sub = "show", ref = path, stdout = SHOW, sleep = 0.3 })
      vim.cmd("Hali info")
      vim.cmd("Hali info")
      assert.is_true(vim.wait(5000, function()
        return #H.argv_lines() == 2
      end, 20))
      H.wait_float()
      H.settle(700)
      assert.equal(1, #H.hali_floats())
      assert.same({ H.show_line(path), H.show_line(path) }, H.argv_lines())
      H.press("q")
      assert.same({}, H.hali_floats())
    end)
  end)

  describe("a file that is not cataloged (4b)", function()
    it("says so, with the exact hali add command quoted for a shell, and runs nothing", function()
      local dir = H.tmpdir()
      local odd = edit(dir .. "/a b's.txt")
      assert.equal(dir .. "/a b's.txt", odd)
      H.route({ sub = "show", ref = odd, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      local shown = H.wait_note(INFO, 3000)
      assert.equal(
        "hali: "
          .. odd
          .. " is not cataloged. Catalog it with (POSIX shell):\nhali add '"
          .. dir
          .. "/a b'\\''s.txt'",
        shown
      )
      H.settle(200)
      assert.same({}, H.hali_floats())
      assert.same({ H.show_line(odd) }, H.argv_lines())
      assert.equal("", H.notes_text(ERROR))
    end)

    it("leaves a plain path bare", function()
      local plain = edit(H.tmpdir() .. "/notes.txt")
      assert.matches("^[A-Za-z0-9._/-]+$", plain)
      H.route({ sub = "show", ref = plain, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      assert.equal(
        "hali: " .. plain .. " is not cataloged. Catalog it with (POSIX shell):\nhali add " .. plain,
        H.wait_note(INFO, 3000)
      )
      H.settle(200)
      assert.same({}, H.hali_floats())
    end)

    it("never runs hali add, whatever the buffer", function()
      local plain = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = plain, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      H.wait_note(INFO, 3000)
      H.settle(300)
      for _, line in ipairs(H.argv_lines()) do
        assert.is_nil(line:find("^add"), line)
        assert.equal(H.show_line(plain), line)
      end
    end)
  end)

  describe("a path with a control character (4c)", function()
    it("gives no command and a sanitised path", function()
      local name = H.tmpdir() .. "/a\nb.txt"
      vim.api.nvim_buf_set_name(0, name)
      H.route({ sub = "show", ref = "*", stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      local shown = H.wait_note(INFO, 3000)
      assert.matches("is not cataloged", shown, 1, true)
      assert.matches("a\\u{a}b.txt", shown, 1, true)
      assert.is_nil(shown:find("hali add", 1, true))
      assert.is_nil(shown:find("a\nb", 1, true))
      assert.same({}, H.hali_floats())
    end)
  end)

  describe("a buffer that is not a file (4d)", function()
    local cases = {
      {
        "an unnamed buffer",
        function()
          vim.cmd("enew")
        end,
      },
      {
        "a named buffer with buftype nofile",
        function()
          vim.cmd("enew")
          vim.bo.buftype = "nofile"
          vim.api.nvim_buf_set_name(0, "/tmp/hali-spec-named-nofile")
        end,
      },
      {
        "a help buffer",
        function()
          vim.cmd("help")
        end,
      },
      {
        "a buffer named oil:///tmp/x",
        function()
          vim.cmd("enew")
          vim.api.nvim_buf_set_name(0, "oil:///tmp/x")
        end,
      },
    }
    for _, case in ipairs(cases) do
      it("warns and runs nothing for " .. case[1], function()
        case[2]()
        H.route({ sub = "show", ref = "*", stdout = SHOW })
        assert.is_true(pcall(vim.cmd, "Hali info"))
        H.wait_note(WARN, 3000)
        H.settle(200)
        assert.same({}, H.argv_lines())
        assert.same({}, H.hali_floats())
        assert.equal("", H.notes_text(ERROR))
        assert.equal("", H.notes_text(INFO))
      end)
    end
  end)

  describe("a failure (4e)", function()
    it("shows the envelope as an error, as :Hali find does, and opens no float", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stderr = LOCKED, exit = 3 })
      vim.cmd("Hali info")
      local shown = H.wait_note(ERROR, 3000)
      assert.matches("another hali process holds the store lock", shown, 1, true)
      assert.matches("Wait for the other hali process to finish", shown, 1, true)
      assert.is_nil(shown:find("usage", 1, true))
      H.settle(200)
      assert.same({}, H.hali_floats())
      assert.equal("", H.notes_text(INFO))
    end)

    it("shows a non-JSON failure as an error too", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stderr_text = "boom: it broke\n", exit = 2 })
      vim.cmd("Hali info")
      local shown = H.wait_note(ERROR, 3000)
      assert.matches("boom: it broke", shown, 1, true)
      assert.same({}, H.hali_floats())
    end)
  end)

  describe("the path and the timing (4f)", function()
    it("passes a symlinked buffer's path as it is, resolving nothing", function()
      local dir = H.tmpdir()
      H.write(dir .. "/real.txt", "x\n")
      assert(vim.uv.fs_symlink(dir .. "/real.txt", dir .. "/link.txt"))
      vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/link.txt"))
      local link = vim.api.nvim_buf_get_name(0)
      assert.equal(dir .. "/link.txt", link)
      H.route({ sub = "show", ref = link, stdout = SHOW })
      vim.cmd("Hali info")
      H.wait_float()
      assert.same({ H.show_line(link) }, H.argv_lines())
    end)

    it("returns before show answers", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stdout = SHOW, sleep = 0.3 })
      local started = vim.uv.hrtime()
      vim.cmd("Hali info")
      local elapsed_ms = (vim.uv.hrtime() - started) / 1e6
      assert.is_true(elapsed_ms < 200, "the command blocked for " .. elapsed_ms .. " ms")
      assert.same({}, H.hali_floats())
      H.wait_float()
    end)

    it("calls show for a file that is gone, so a Missing Resource still gets its card", function()
      local gone = H.tmpdir() .. "/gone.txt"
      vim.api.nvim_buf_set_name(0, gone)
      H.route({ sub = "show", ref = gone, stdout = RELATIONS })
      vim.cmd("Hali info")
      local win, buf = H.wait_float()
      assert.equal("r1  [missing]", lines_of(buf)[1])
      assert.equal("r1", title_of(win))
      assert.same({ H.show_line(gone) }, H.argv_lines())
    end)
  end)

  describe("the command (4g)", function()
    it("completes info next to find", function()
      local names = vim.fn.getcompletion("Hali ", "cmdline")
      assert.is_true(vim.tbl_contains(names, "info"), vim.inspect(names))
      assert.is_true(vim.tbl_contains(names, "find"), vim.inspect(names))
      assert.same({ "info" }, vim.fn.getcompletion("Hali i", "cmdline"))
    end)

    it("names every subcommand in its usage text", function()
      assert.is_true(pcall(vim.cmd, "Hali frobnicate"))
      assert.matches(":Hali find|concepts|types|related|info", H.wait_note(ERROR, 3000), 1, true)
      H.settle(100)
      assert.same({}, H.argv_lines())
    end)

    it("works without Telescope", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stdout = SHOW })
      local searchers = package.loaders
      local blocker = function(name)
        if name == "telescope" or name:match("^telescope%.") then
          error("telescope is blocked by the spec")
        end
        return nil
      end
      local saved = {}
      for name in pairs(package.loaded) do
        if name == "telescope" or name:match("^telescope%.") then
          saved[name] = package.loaded[name]
          package.loaded[name] = nil
        end
      end
      table.insert(searchers, 1, blocker)
      local ok, err = pcall(function()
        vim.cmd("Hali info")
        local win = H.wait_float()
        assert.is_true(vim.api.nvim_win_is_valid(win))
      end)
      table.remove(searchers, 1)
      for name, module in pairs(saved) do
        package.loaded[name] = module
      end
      assert.is_true(ok, tostring(err))
    end)
  end)
end)
