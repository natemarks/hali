-- #29 goal map 6a-6c: the plugin never runs a mutating hali command (spec §10, read-only).
local H = require("spec.helpers")

local OPEN = "cli_open__find_open_config_json"
local TAGS = "cli_find__find_tag_json"
local KEYS = { "<CR>", "<C-v>", "<C-x>", "<C-t>", "<C-o>", "<C-y>" }

describe("the read-only guarantee", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  it("cli.run refuses every subcommand but find, show and describe, and spawns nothing", function()
    H.setup()
    local cli = require("hali.cli")
    local refused = {}
    for _, sub in ipairs({
      "add",
      "new",
      "scan",
      "edit",
      "relate",
      "unrelate",
      "forget",
      "refresh",
      "relink",
      "concept",
      "type",
      "relation",
      "skill",
      "--dry-run",
      "--yes",
      "",
    }) do
      table.insert(refused, { sub, "x" })
    end
    table.insert(refused, { "--dry-run", "add", "x" })
    table.insert(refused, { "--yes", "forget", "x" })
    table.insert(refused, { "", "find" })
    for _, args in ipairs(refused) do
      pcall(cli.run, args, function() end)
    end
    H.settle(300)
    assert.same({}, H.argv_lines())
  end)

  it("every entry point and action sends exactly find --json --limit <max_results>", function()
    H.setup()
    require("telescope").load_extension("hali")
    local calls = 0
    local function one_find(open_picker, key, record)
      H.reset_ui()
      open_picker()
      calls = calls + 1
      local picker = H.wait_for_picker()
      if key then
        H.select(picker, record.id)
        H.press(key)
      end
    end

    -- Every action on an editable, a non-editable, a launchable and a Missing Resource.
    local cases = {
      { OPEN, "notes" },
      { OPEN, "README" },
      { OPEN, "run" },
      { OPEN, "app" },
    }
    for _, case in ipairs(cases) do
      H.serve({ stdout = case[1] })
      local record = H.by_title(H.records(case[1]), case[2])
      for _, key in ipairs(KEYS) do
        one_find(function()
          vim.cmd("Hali find")
        end, key, record)
      end
    end
    H.serve({ stdout = TAGS })
    local missing = H.by_title(H.records(TAGS), "dog doc")
    for _, key in ipairs(KEYS) do
      one_find(function()
        vim.cmd("Hali find")
      end, key, missing)
    end

    -- The other entry points.
    one_find(function()
      vim.cmd("Telescope hali find")
    end)
    one_find(function()
      vim.cmd("Telescope hali")
    end)

    -- The error envelopes, whose suggested command is a mutating one.
    for _, envelope in ipairs({
      { "cli_tag__unknown_concept_json_envelope", 1 },
      { "cli_lock__store_locked_json_envelope", 3 },
    }) do
      H.reset_ui()
      H.serve({ stderr = envelope[1], exit = envelope[2] })
      vim.cmd("Hali find")
      calls = calls + 1
      H.wait_note(vim.log.levels.ERROR)
    end
    H.settle(300)

    local lines = H.argv_lines()
    assert.is_equal(calls, #lines)
    for _, line in ipairs(lines) do
      assert.is_equal(H.FIND_LINE, line)
    end
  end)

  describe("the source", function()
    local SPAWNERS = {
      "vim.system",
      "fn.system",
      "systemlist",
      "jobstart",
      "termopen",
      "io.popen",
      "os.execute",
      "uv.spawn",
      "loop.spawn",
      "nvim_call_function",
      'vim.fn["system"]',
      "vim.fn['system']",
      'vim.cmd("!',
      "vim.cmd('!",
      "vim.cmd.terminal",
      ":terminal",
      "nvim_exec2",
      "nvim_exec(",
      'nvim_command("!',
      "nvim_command('!",
    }

    local function sources()
      local files = vim.fn.glob(H.root .. "/lua/**/*.lua", false, true)
      vim.list_extend(files, vim.fn.glob(H.root .. "/plugin/*.lua", false, true))
      return files
    end

    local function read(path)
      return table.concat(vim.fn.readfile(path), "\n")
    end

    it("spawns processes only in lua/hali/cli.lua", function()
      local cli_path = H.root .. "/lua/hali/cli.lua"
      assert.is_equal(1, vim.fn.filereadable(cli_path), cli_path .. " is missing")
      assert.is_truthy(read(cli_path):find("vim.system", 1, true))
      for _, path in ipairs(sources()) do
        if path ~= cli_path then
          local text = read(path)
          for _, token in ipairs(SPAWNERS) do
            assert.is_nil(text:find(token, 1, true), path .. " uses " .. token)
          end
        end
      end
    end)

    it("calls vim.ui.open only in lua/hali/open.lua", function()
      local open_path = H.root .. "/lua/hali/open.lua"
      assert.is_equal(1, vim.fn.filereadable(open_path), open_path .. " is missing")
      assert.is_truthy(read(open_path):find("vim.ui.open", 1, true))
      for _, path in ipairs(sources()) do
        if path ~= open_path then
          assert.is_nil(read(path):find("vim.ui.open", 1, true), path .. " uses vim.ui.open")
        end
      end
    end)
  end)
end)
