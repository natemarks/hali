-- #30 goal map 3a-3k: the find picker's preview, seen through `:Hali find` on a 200x50 screen
-- (Telescope shows no preview below 120 columns). The fake `hali` answers `show` by route.
local H = require("spec.helpers")

local OPEN = "cli_open__find_open_config_json"
local RELATIONS = "cli_relation__show_relations_json"

local watch
local timer
local next_id = 0

local function new_id()
  next_id = next_id + 1
  return string.format("0192f0c4-0000-7000-8000-0000000b%04d", next_id)
end

--- An editable, present-looking record for a path.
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

--- Serve `records` to `:Hali find` and open the picker.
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

--- Every loaded buffer's text, joined: what, if anything, was drawn anywhere.
local function all_buffer_text()
  local texts = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      table.insert(texts, table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
    end
  end
  return table.concat(texts, "\n")
end

describe("the find picker's preview", function()
  before_each(function()
    H.reset()
    H.wide()
    H.setup()
    next_id = 0
  end)
  after_each(function()
    if watch then
      watch.restore()
      watch = nil
    end
    if timer then
      timer:stop()
      timer:close()
      timer = nil
    end
    H.cleanup()
  end)

  describe("an editable file that is there (3a)", function()
    it("shows its lines, starts no process for them, and reads the filetype", function()
      local path = H.write(H.tmpdir() .. "/note.md", "# Title\nline two\n")
      local record = file_record(path)
      watch = H.watch_spawns()
      local picker = open({ record })
      local lines = H.wait_preview(picker, "line two")
      assert.equal("# Title", lines[1])
      assert.equal("line two", lines[2])
      assert.is_true(#lines <= 3, vim.inspect(lines))
      local joined = table.concat(lines, "\n")
      assert.is_nil(joined:find("preview stops", 1, true))
      assert.is_nil(joined:find("Types  ", 1, true))
      assert.is_true(
        vim.wait(2000, function()
          return vim.bo[H.preview_buf(picker)].filetype == "markdown"
        end, 20),
        "filetype " .. vim.bo[H.preview_buf(picker)].filetype
      )
      H.settle(200)
      assert.same({ H.FIND_LINE }, H.argv_lines())
      local spawned = watch.spawned()
      assert.equal(1, #spawned, vim.inspect(spawned))
      assert.matches("find", spawned[1], 1, true)
    end)

    it(
      "reads a path with spaces and Ex or shell metacharacters literally, running nothing",
      function()
        local dir = H.tmpdir()
        vim.api.nvim_set_current_dir(dir)
        local path = H.write(dir .. '/x"`touch PWNED`" $(touch PWNED2) %#|.txt', "literal\n")
        local record = file_record(path)
        watch = H.watch_spawns()
        local picker = open({ record })
        H.wait_preview(picker, "literal")
        H.settle(200)
        assert.is_nil(vim.uv.fs_stat(dir .. "/PWNED"))
        assert.is_nil(vim.uv.fs_stat(dir .. "/PWNED2"))
        assert.same({ H.FIND_LINE }, H.argv_lines())
        assert.equal(1, #watch.spawned(), vim.inspect(watch.spawned()))
      end
    )
  end)

  describe("a Resource that opens externally (3b)", function()
    it("shows the card from show, called once with the id after --", function()
      local readme = H.by_title(H.records(OPEN), "README")
      H.route({ sub = "show", ref = readme.id, stdout = "cli_open__show_readme_json" })
      local picker = open({ readme })
      local lines = H.wait_preview(picker, "Attributed")
      assert.equal("README", lines[1])
      assert.is_truthy(
        count(lines, "Media type  text/markdown  ↗ opens with the system opener") == 1,
        table.concat(lines, "\n")
      )
      H.settle(200)
      assert.same({ H.FIND_LINE, H.show_line(readme.id) }, H.argv_lines())
    end)
  end)

  describe("a Missing Resource (3c)", function()
    it("shows the card and never reads a file that is there", function()
      local path = H.write(H.tmpdir() .. "/secret.txt", "SECRET\n")
      local record = file_record(path, { missing = true })
      route_show(record, "Tester", { fields = { missing = true } })
      local picker = open({ record })
      local lines = H.wait_preview(picker, "Attributed", { never = "SECRET" })
      assert.equal("doc  [missing]", lines[1])
      assert.is_truthy(table.concat(lines, "\n"):find("hali relink", 1, true))
      H.settle(200)
      assert.same({ H.FIND_LINE, H.show_line(record.id) }, H.argv_lines())
    end)

    it("draws the card of the relations golden for a Missing record", function()
      local golden = H.snap_json(RELATIONS).resource
      local record = H.record({
        id = golden.id,
        path = golden.path,
        title = "dog doc",
        missing = true,
      })
      H.route({ sub = "show", ref = record.id, stdout = RELATIONS })
      local picker = open({ record })
      local lines = H.wait_preview(picker, "Relations (4)")
      assert.equal("r1  [missing]", lines[1])
      assert.is_truthy(
        count(lines, "  -> dcterms:isPartOf  r2  /fixtures/relations/r2.txt  [missing]") == 1
      )
      assert.same({ H.FIND_LINE, H.show_line(record.id) }, H.argv_lines())
    end)
  end)

  describe("what is read (3d)", function()
    it("stops at 256 KiB and says so on a last line", function()
      local path = H.write(H.tmpdir() .. "/big.txt", string.rep(string.rep("x", 99) .. "\n", 3072))
      assert.equal(300 * 1024, vim.uv.fs_stat(path).size)
      local record = file_record(path)
      local picker = open({ record })
      local lines = H.wait_preview(picker, "preview stops at 256 KiB")
      assert.equal("… preview stops at 256 KiB", lines[#lines])
      local bytes = 0
      for i = 1, #lines - 1 do
        bytes = bytes + #lines[i] + 1
      end
      assert.is_true(bytes <= 256 * 1024 + 1, bytes .. " bytes were shown")
      assert.is_true(bytes >= 256 * 1024 - 200, "only " .. bytes .. " bytes were shown")
    end)

    it("gives the card, not the bytes, for binary content", function()
      for _, content in ipairs({ "abc\0def", string.rep("a", 100000) .. "\0tail" }) do
        H.reset()
        H.wide()
        H.setup()
        local path = H.write(H.tmpdir() .. "/blob.txt", content)
        local record = file_record(path)
        route_show(record)
        local picker = open({ record })
        local lines = H.wait_preview(picker, "Attributed", { never = "abc" })
        assert.equal("Not previewed: binary content", lines[1])
        assert.equal("doc", lines[2])
        assert.is_nil(table.concat(lines, "\n"):find("tail", 1, true))
      end
    end)
  end)

  describe("what is not a plain file (3e)", function()
    local function mkfifo(path)
      local done = vim.system({ "mkfifo", path }):wait()
      assert.equal(0, done.code, "mkfifo failed: " .. tostring(done.stderr))
      return path
    end

    local cases = {
      {
        "a FIFO with no writer",
        "not a regular file",
        function(dir)
          return mkfifo(dir .. "/fifo")
        end,
      },
      {
        "/dev/zero",
        "not a regular file",
        function()
          return "/dev/zero"
        end,
      },
      {
        "a directory",
        "not a regular file",
        function(dir)
          vim.fn.mkdir(dir .. "/sub", "p")
          return dir .. "/sub"
        end,
      },
      {
        "a symlink to a readable file",
        "a symbolic link",
        function(dir)
          H.write(dir .. "/target.txt", "TARGET-CONTENT\n")
          assert(vim.uv.fs_symlink(dir .. "/target.txt", dir .. "/link.txt"))
          return dir .. "/link.txt"
        end,
      },
      {
        "a dangling symlink",
        "a symbolic link",
        function(dir)
          assert(vim.uv.fs_symlink(dir .. "/nowhere", dir .. "/dangling"))
          return dir .. "/dangling"
        end,
      },
    }

    for _, case in ipairs(cases) do
      it("gives the card with its reason for " .. case[1] .. ", within 2 s", function()
        local ticks = 0
        timer = assert(vim.uv.new_timer())
        timer:start(
          0,
          50,
          vim.schedule_wrap(function()
            ticks = ticks + 1
          end)
        )
        local path = case[3](H.tmpdir())
        local record = file_record(path)
        route_show(record)
        local picker = open({ record })
        local lines = H.wait_preview(
          picker,
          "Not previewed: " .. case[2],
          { timeout = 2000, never = "TARGET-CONTENT" }
        )
        assert.equal("Not previewed: " .. case[2], lines[1])
        lines = H.wait_preview(picker, "Attributed", { never = "TARGET-CONTENT" })
        assert.equal("Not previewed: " .. case[2], lines[1])
        -- Neovim is still running its event loop.
        local before = ticks
        assert.is_true(
          vim.wait(1000, function()
            return ticks >= before + 3
          end, 20),
          "the event loop stopped"
        )
      end)
    end
  end)

  describe("a path that is not absolute (3f)", function()
    local function relative_case(path_of, home_file)
      return function()
        local dir = H.tmpdir()
        vim.env.HOME = dir
        vim.api.nvim_set_current_dir(dir)
        H.write(dir .. home_file, "SECRET\n")
        local record = file_record(path_of(dir))
        route_show(record)
        local picker = open({ record })
        local lines = H.wait_preview(picker, "Attributed", { never = "SECRET" })
        assert.equal("Not previewed: not an absolute path", lines[1])
      end
    end

    it("is not read relative to the current directory", function()
      relative_case(function()
        return "relative/x"
      end, "/relative/x")()
    end)

    it("does not expand ~", function()
      relative_case(function()
        return "~/x"
      end, "/x")()
    end)

    it("does not expand $HOME", function()
      relative_case(function()
        return "$HOME/x"
      end, "/x")()
    end)

    it("reads an absolute path literally, a directory named $HOME or ~ included", function()
      local dir = H.tmpdir()
      vim.env.HOME = dir
      local path = H.write(dir .. "/$HOME", "LITERAL-DOLLAR\n")
      local picker = open({ file_record(path) })
      H.wait_preview(picker, "LITERAL-DOLLAR")
      H.reset_ui()
      H.wide()
      path = H.write(dir .. "/~/y.txt", "LITERAL-TILDE\n")
      picker = open({ file_record(path) })
      H.wait_preview(picker, "LITERAL-TILDE")
    end)
  end)

  describe("loading, then show (3g)", function()
    it("draws the find record with loading… first, then the show data", function()
      local record = card_record("slow")
      route_show(record, "Agent-S", { route = { sleep = 0.3 } })
      local picker = open({ record })
      local lines = H.wait_preview(picker, "loading…")
      assert.equal("slow", lines[1])
      assert.equal(1, count(lines, "Relations   loading…"), table.concat(lines, "\n"))
      assert.equal(1, count(lines, "Catalog record  loading…"), table.concat(lines, "\n"))
      lines = H.wait_preview(picker, "Agent-S")
      assert.is_nil(table.concat(lines, "\n"):find("loading…", 1, true))
      assert.equal("slow", lines[1])
    end)

    it("caches show by id for the picker session: A, B, A spawns show A once", function()
      local a, b = card_record("alpha"), card_record("beta")
      route_show(a, "Agent-A")
      route_show(b, "Agent-B")
      local picker = open({ a, b })
      -- The entry that is selected first has its show answered and cached before we move.
      H.wait_preview(picker, "Attributed")
      H.select(picker, a.id)
      H.wait_preview(picker, "Agent-A")
      H.select(picker, b.id)
      H.wait_preview(picker, "Agent-B")
      H.select(picker, a.id)
      local lines = H.wait_preview(picker, "Agent-A")
      assert.equal("alpha", lines[1])
      H.settle(300)
      local log = H.argv_lines()
      assert.equal(1, count(log, H.show_line(a.id)), vim.inspect(log))
      assert.equal(1, count(log, H.show_line(b.id)), vim.inspect(log))
      assert.equal(1, count(log, H.FIND_LINE), vim.inspect(log))
      assert.equal(3, #log, vim.inspect(log))
    end)
  end)

  describe("moving on while show is pending (3h)", function()
    it("never draws or caches the abandoned answer, and asks again when reselected", function()
      local a, b = card_record("alpha"), card_record("beta")
      route_show(a, "Agent-A", { route = { sleep = 1 } })
      route_show(b, "Agent-B")
      local picker = open({ a, b })
      H.select(picker, a.id)
      H.wait_preview(picker, "loading…")
      H.select(picker, b.id)
      H.wait_preview(picker, "Agent-B")
      local asked = count(H.argv_lines(), H.show_line(a.id))
      -- A's show would have answered by now: it must not be drawn anywhere.
      H.settle(1400)
      assert.is_nil(all_buffer_text():find("Agent-A", 1, true), "A's answer was drawn")
      assert.equal(0, #H.notes_text(vim.log.levels.ERROR))
      assert.equal("", vim.v.errmsg)
      assert.is_truthy(table.concat(H.preview_lines(picker), "\n"):find("Agent-B", 1, true))

      H.select(picker, a.id)
      local lines = H.wait_preview(picker, "Agent-A", { timeout = 6000 })
      assert.equal("alpha", lines[1])
      assert.is_nil(table.concat(lines, "\n"):find("unavailable", 1, true))
      assert.equal(asked + 1, count(H.argv_lines(), H.show_line(a.id)), vim.inspect(H.argv_lines()))
      assert.equal(1, count(H.argv_lines(), H.show_line(b.id)), vim.inspect(H.argv_lines()))
    end)
  end)

  describe("a show error (3i)", function()
    it("is drawn inline with HaliCardError and never notified", function()
      local record = card_record("gone")
      H.route({
        sub = "show",
        ref = record.id,
        stderr = "cli_resource__show_unknown_resource_json_envelope",
        exit = 1,
      })
      local picker = open({ record })
      local lines = H.wait_preview(picker, "unavailable")
      local joined = table.concat(lines, "\n")
      assert.is_truthy(joined:find("no cataloged Resource matches", 1, true), joined)
      assert.equal("gone", lines[1])
      assert.is_nil(joined:find("loading…", 1, true))
      assert.is_true(H.buffer_groups(H.preview_buf(picker)).HaliCardError)
      H.settle(300)
      assert.same({}, H.notes)
      assert.equal("", vim.v.errmsg)
    end)
  end)

  describe("closing the picker while show is pending (3j)", function()
    it("leaves no notification, no error and no window", function()
      local record = card_record("slow")
      route_show(record, "Agent-S", { route = { sleep = 1 } })
      local picker = open({ record })
      H.wait_preview(picker, "loading…")
      require("telescope.actions").close(H.picker_buf())
      assert.is_false(H.picker_open())
      H.settle(1400)
      assert.same({}, H.notes)
      assert.equal("", vim.v.errmsg)
      assert.is_false(H.picker_open())
      assert.equal(1, #vim.api.nvim_list_wins())
      assert.is_nil(all_buffer_text():find("Agent-S", 1, true))
    end)
  end)
end)
