-- #30 goal map 5a-5b: with previews and `:Hali info`, the plugin still never runs a mutating
-- hali command (spec §10), and it never uses Telescope's file previewer.
local H = require("spec.helpers")

local OPEN = "cli_open__find_open_config_json"
local TAGS = "cli_find__find_tag_json"
local KEYS = { "<CR>", "<C-v>", "<C-x>", "<C-t>", "<C-o>", "<C-y>" }
local SHOW = "cli_resource__show_json"
local UNKNOWN = "cli_resource__show_unknown_resource_json_envelope"

describe("the read-only guarantee with previews", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  it("sends only find and show --json -- <id or path> from pickers, keys and :Hali info", function()
    H.wide()
    H.setup()
    local allowed = { [H.FIND_LINE] = true }
    local function allow_show(ref)
      allowed[H.show_line(ref)] = true
    end

    -- Every entry of two goldens gets a show answer of its own.
    local golden_records = {}
    for _, name in ipairs({ OPEN, TAGS }) do
      golden_records[name] = H.records(name)
      for _, record in ipairs(golden_records[name]) do
        H.route({
          sub = "show",
          ref = record.id,
          resource = H.show_resource(record),
        })
        allow_show(record.id)
      end
    end

    local sessions = 0
    for _, name in ipairs({ OPEN, TAGS }) do
      H.serve({ stdout = name })
      for _, key in ipairs(KEYS) do
        H.reset_ui()
        vim.cmd("Hali find")
        sessions = sessions + 1
        local picker = H.wait_for_picker(#golden_records[name])
        -- Walk every entry, so every preview (a card, or a read of a file that is not there).
        for _, record in ipairs(golden_records[name]) do
          H.select(picker, record.id)
          H.wait_preview(picker, record.title)
        end
        local last = golden_records[name][#golden_records[name]]
        H.select(picker, last.id)
        H.press(key)
      end
    end

    -- :Hali info on a cataloged, an uncataloged and a non-file buffer, and the failures.
    H.reset_ui()
    local dir = H.tmpdir()
    local known = dir .. "/known.txt"
    local unknown = dir .. "/unknown.txt"
    for _, path in ipairs({ known, unknown }) do
      H.write(path, "x\n")
    end
    H.route({ sub = "show", ref = known, stdout = SHOW })
    H.route({ sub = "show", ref = unknown, stderr = UNKNOWN, exit = 1 })
    allow_show(known)
    allow_show(unknown)

    vim.cmd("edit " .. vim.fn.fnameescape(known))
    vim.cmd("Hali info")
    H.wait_float()
    H.press("q")

    vim.cmd("edit " .. vim.fn.fnameescape(unknown))
    vim.cmd("Hali info")
    H.wait_note(vim.log.levels.INFO, 3000)

    vim.cmd("enew")
    vim.cmd("Hali info")
    H.wait_note(vim.log.levels.WARN, 3000)

    for _, envelope in ipairs({
      { "cli_tag__unknown_concept_json_envelope", 1 },
      { "cli_lock__store_locked_json_envelope", 3 },
    }) do
      H.reset_ui()
      H.serve({ stderr = envelope[1], exit = envelope[2] })
      vim.cmd("Hali find")
      H.wait_note(vim.log.levels.ERROR, 3000)
    end
    H.settle(300)

    local lines = H.argv_lines()
    assert.is_true(#lines > sessions, "only " .. #lines .. " calls for " .. sessions .. " pickers")
    local shows = 0
    for _, line in ipairs(lines) do
      assert.is_true(allowed[line] == true, "an unexpected call: " .. vim.inspect(line))
      assert.is_nil(line:find("^add"), line)
      if vim.startswith(line, "show\t") then
        shows = shows + 1
      end
    end
    assert.is_true(shows >= 4, "only " .. shows .. " show calls")
  end)

  describe("the source", function()
    local FORBIDDEN = {
      "buffer_previewer_maker",
      "file_previewer",
      "file_maker",
      "vim_buffer_cat",
    }

    local function sources()
      local files = vim.fn.glob(H.root .. "/lua/**/*.lua", false, true)
      vim.list_extend(files, vim.fn.glob(H.root .. "/plugin/*.lua", false, true))
      return files
    end

    local function read(path)
      return table.concat(vim.fn.readfile(path), "\n")
    end

    it("never names Telescope's file previewer or its helpers", function()
      for _, path in ipairs(sources()) do
        local text = read(path)
        for _, token in ipairs(FORBIDDEN) do
          assert.is_nil(text:find(token, 1, true), path .. " names " .. token)
        end
      end
    end)

    it(
      "has card.lua, info.lua, text.lua and preview.lua, and the first two need no Telescope",
      function()
        for _, name in ipairs({ "card", "info", "text", "preview" }) do
          local path = H.root .. "/lua/hali/" .. name .. ".lua"
          assert.is_equal(1, vim.fn.filereadable(path), path .. " is missing")
        end
        for _, name in ipairs({ "card", "info", "text" }) do
          local path = H.root .. "/lua/hali/" .. name .. ".lua"
          local text = read(path)
          assert.is_nil(text:find("require%s*%(?%s*[\"']telescope"), path .. " requires telescope")
          assert.is_nil(text:find("hali.pickers", 1, true), path .. " requires hali.pickers")
          assert.is_nil(text:find("hali.preview", 1, true), path .. " requires hali.preview")
        end
      end
    )

    it("builds the preview on new_buffer_previewer", function()
      local path = H.root .. "/lua/hali/preview.lua"
      assert.is_equal(1, vim.fn.filereadable(path), path .. " is missing")
      assert.is_truthy(read(path):find("new_buffer_previewer", 1, true))
    end)
  end)
end)
