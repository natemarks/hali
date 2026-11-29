-- #30 goal map 10, 11, 13, 18, 21: review and security findings on `hali.text`, `cli.run` and
-- `:Hali info`: a backslash in a path, a NUL in an envelope, long title and tags lines, a buffer
-- that is gone when `show` answers, and a path that starts with `-`.
local H = require("spec.helpers")

local SHOW = "cli_resource__show_json"
local UNKNOWN = "cli_resource__show_unknown_resource_json_envelope"
local LOCKED = "cli_lock__store_locked_json_envelope"
local INFO, ERROR = vim.log.levels.INFO, vim.log.levels.ERROR

-- An error envelope whose message holds a NUL (JSON `\u0000`).
local NUL_ENVELOPE = '{"schema_version":1,"error":{"rule":"STORE_LOCKED","message":"a\\u0000b",'
  .. '"details":{},"suggested_fix":null,"suggested_command":null}}\n'

--- Open a real file in the current window; return its path as Neovim names it.
local function edit(path, text)
  H.write(path, text or "hello\n")
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_buf_get_name(0)
end

local function lines_of(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe("review and security findings", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("a backslash in the path of a file that is not cataloged (10)", function()
    local function not_cataloged(name)
      local path = edit(H.tmpdir() .. "/" .. name)
      H.route({ sub = "show", ref = path, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      local shown = H.wait_note(INFO, 3000)
      return path, shown
    end

    local names = {
      { "a quote, a semicolon and a backslash", "x\\';id;#" },
      { "a backslash inside the name", "a\\b" },
      { "a trailing backslash", "a\\" },
    }
    for _, case in ipairs(names) do
      it("gives no hali add command for " .. case[1], function()
        local path, shown = not_cataloged(case[2])
        assert.matches("is not cataloged", shown, 1, true)
        assert.matches(case[2], shown, 1, true)
        assert.is_nil(shown:find("hali add", 1, true), shown)
        assert.matches("by hand", shown, 1, true)
        assert.same({ H.show_line(path) }, H.argv_lines())
        assert.same({}, H.hali_floats())
      end)
    end

    it("still quotes a path with a quote and a dollar sign so a shell reads it back", function()
      local path = edit(H.tmpdir() .. "/it's $HOME.txt")
      H.route({ sub = "show", ref = path, stderr = UNKNOWN, exit = 1 })
      vim.cmd("Hali info")
      local shown = H.wait_note(INFO, 3000)
      local quoted = shown:match("\nhali add (.+)$")
      assert.is_truthy(quoted, shown)
      local done = vim.system({ "sh", "-c", "printf %s " .. quoted }):wait()
      assert.equal(path, done.stdout)
    end)
  end)

  describe("a path that starts with a dash (21)", function()
    it("is single-quoted, so a shell cannot read it as an option", function()
      local text = require("hali.text")
      assert.equal("'-x'", text.shell_quote("-x"))
      assert.equal("'-'", text.shell_quote("-"))
      assert.equal("'--help'", text.shell_quote("--help"))
    end)

    it("keeps a plain absolute path, dashes inside it included, bare", function()
      local text = require("hali.text")
      assert.equal("/tmp/-x/a-b.txt", text.shell_quote("/tmp/-x/a-b.txt"))
    end)
  end)

  describe("a NUL in an envelope field (11)", function()
    it("cli.run gives the sanitised text and does not throw", function()
      H.serve({ stderr_text = NUL_ENVELOPE, exit = 1 })
      local got = {}
      require("hali.cli").run({ "show", "x" }, function(err, data, envelope)
        got = { done = true, err = err, data = data, envelope = envelope }
      end)
      local ok = vim.wait(5000, function()
        return got.done
      end, 20)
      assert.is_true(ok, "on_done was never called")
      assert.equal("hali: a\\u{0}b", got.err)
      assert.is_nil(got.data)
      assert.equal("", vim.v.errmsg)
    end)

    it("cli.run does the same for find", function()
      H.serve({ stderr_text = NUL_ENVELOPE, exit = 1 })
      local got = {}
      require("hali.cli").run({ "find" }, function(err)
        got = { done = true, err = err }
      end)
      local ok = vim.wait(5000, function()
        return got.done
      end, 20)
      assert.is_true(ok, "on_done was never called")
      assert.equal("hali: a\\u{0}b", got.err)
    end)

    it(":Hali info gives the ERROR notification and no Lua error", function()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({ sub = "show", ref = path, stderr_text = NUL_ENVELOPE, exit = 1 })
      vim.cmd("Hali info")
      local shown = H.wait_note(ERROR, 3000)
      assert.equal("hali: a\\u{0}b", shown)
      assert.equal("", vim.v.errmsg)
      assert.same({}, H.hali_floats())
    end)
  end)

  describe("a long title or tags line in the card (13)", function()
    local function long_resource(path, fields)
      return H.show_resource(
        H.record(
          vim.tbl_extend("force", { path = path, title = string.rep("x", 200) }, fields or {})
        )
      )
    end

    it("cuts the title at 120 characters with …, after sanitising", function()
      local card = require("hali.card")
      local lines = card.render(long_resource("/tmp/p"))
      assert.is_true(vim.fn.strchars(lines[1]) <= 121, lines[1])
      assert.is_true(vim.fn.strchars(lines[1]) >= 120, lines[1])
      assert.equal("…", vim.fn.strcharpart(lines[1], vim.fn.strchars(lines[1]) - 1, 1))
      assert.equal(string.rep("x", 119), lines[1]:sub(1, 119))

      -- Cut after sanitising: no raw bidi control survives, and a cut inside an escape is fine.
      local title = string.rep("a", 118) .. "\u{202e}" .. string.rep("b", 100)
      lines = card.render(long_resource("/tmp/p", { title = title }))
      assert.is_nil(lines[1]:find("\u{202e}", 1, true))
      assert.equal(string.rep("a", 118) .. "\\", lines[1]:sub(1, 119))
      assert.is_true(vim.fn.strchars(lines[1]) <= 121, lines[1])
    end)

    it("cuts on a character boundary", function()
      local lines =
        require("hali.card").render(long_resource("/tmp/p", { title = string.rep("é", 200) }))
      assert.is_true(vim.fn.strchars(lines[1]) <= 121, lines[1])
      assert.equal(string.rep("é", 119), vim.fn.strcharpart(lines[1], 0, 119))
      assert.is_nil(lines[1]:find("[\192-\255]$"))
      assert.is_nil(lines[1]:find("\195[^\128-\191]"))
    end)

    it("counts characters, not columns, for a wide character", function()
      local lines =
        require("hali.card").render(long_resource("/tmp/p", { title = string.rep("日", 200) }))
      assert.is_true(vim.fn.strchars(lines[1]) <= 121, lines[1])
      assert.equal(string.rep("日", 119), vim.fn.strcharpart(lines[1], 0, 119))
    end)

    it("leaves a title of 120 characters whole", function()
      local title = string.rep("x", 120)
      local lines = require("hali.card").render(long_resource("/tmp/p", { title = title }))
      assert.equal(title, lines[1])
    end)

    it("caps the tags line the same way", function()
      local tags = { { id = "t1", label = string.rep("t", 200) } }
      local lines = require("hali.card").render(long_resource("/tmp/p", { tags = tags }))
      local found
      for _, line in ipairs(lines) do
        if line:find("^Tags ") then
          found = line
        end
      end
      assert.is_truthy(found, table.concat(lines, "\n"))
      assert.is_true(vim.fn.strchars(found) <= 121, found)
      assert.is_true(vim.fn.strchars(found) >= 120, found)
      assert.equal("…", vim.fn.strcharpart(found, vim.fn.strchars(found) - 1, 1))
    end)

    it("puts [missing] and [stale] before the cut title", function()
      local card = require("hali.card")
      for marker, field in pairs({ ["[missing]"] = "missing", ["[stale]"] = "stale" }) do
        local lines = card.render(long_resource("/tmp/p", { [field] = true }))
        local at = lines[1]:find(marker, 1, true)
        assert.is_truthy(at, lines[1])
        assert.is_true(vim.fn.strdisplaywidth(lines[1]:sub(1, at - 1)) < 140, lines[1])
      end
    end)

    it("does not wrap in the :Hali info float, and every card line has a row", function()
      H.wide()
      local path = edit(H.tmpdir() .. "/notes.txt")
      H.route({
        sub = "show",
        ref = path,
        resource = long_resource("/tmp/" .. string.rep("p", 245)),
      })
      vim.cmd("Hali info")
      local win, buf = H.wait_float()
      assert.is_false(vim.wo[win].wrap)
      local config = vim.api.nvim_win_get_config(win)
      assert.is_true(config.width <= 100)
      assert.equal(#lines_of(buf), config.height)
      assert.is_true(vim.fn.strchars(lines_of(buf)[1]) <= 121, lines_of(buf)[1])
      assert.matches("Attributed", table.concat(lines_of(buf), "\n"), 1, true)
    end)
  end)

  describe("a buffer that is gone when show answers (18)", function()
    --- Run `:Hali info` on a file, then leave it; return the buffer and window we are left in.
    local function info_then(leave, route)
      local path = edit(H.tmpdir() .. "/notes.txt")
      route.ref = path
      route.sub = "show"
      route.sleep = 0.5
      H.route(route)
      vim.cmd("Hali info")
      leave()
      return path, vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
    end

    local function answered(ref)
      local ok = vim.wait(4000, function()
        return vim.tbl_contains(H.done_lines(), ref)
      end, 20)
      assert.is_true(ok, "show never finished")
      H.settle(300)
    end

    it("opens no float and keeps the focus after :enew", function()
      local path, buf, win = info_then(function()
        vim.cmd("enew")
      end, { stdout = SHOW })
      answered(path)
      assert.same({}, H.hali_floats())
      assert.equal(win, vim.api.nvim_get_current_win())
      assert.equal(buf, vim.api.nvim_get_current_buf())
      assert.equal("", H.notes_text(ERROR))
    end)

    it("opens no float and keeps the focus after the window changed", function()
      local path, buf, win = info_then(function()
        vim.cmd("new")
      end, { stdout = SHOW })
      answered(path)
      assert.same({}, H.hali_floats())
      assert.equal(win, vim.api.nvim_get_current_win())
      assert.equal(buf, vim.api.nvim_get_current_buf())
    end)

    it("still tells that the file is not cataloged, with no float", function()
      info_then(function()
        vim.cmd("enew")
      end, { stderr = UNKNOWN, exit = 1 })
      local shown = H.wait_note(INFO, 4000)
      assert.matches("is not cataloged", shown, 1, true)
      assert.same({}, H.hali_floats())
    end)

    it("still shows an error, with no float", function()
      info_then(function()
        vim.cmd("enew")
      end, { stderr = LOCKED, exit = 3 })
      local shown = H.wait_note(ERROR, 4000)
      assert.matches("hali: ", shown, 1, true)
      assert.same({}, H.hali_floats())
    end)
  end)
end)
