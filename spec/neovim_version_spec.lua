-- #32 goal map 4: below Neovim 0.12, `plugin/hali.lua` still defines `:Hali`, but any use of it,
-- and `require("hali").setup()`, give an ERROR and nothing else: no Lua error, nothing spawned.
-- "Below 0.12" is `vim.fn.has("nvim-0.12") == 0`, stubbed by `H.stub_has`.
local H = require("spec.helpers")

local ERROR = vim.log.levels.ERROR

local function version()
  local v = vim.version()
  return string.format("%d.%d.%d", v.major, v.minor, v.patch)
end

local MESSAGE = "hali: hali.nvim needs Neovim 0.12 or later; this is " .. version()

--- Source `plugin/hali.lua` again, the way Neovim does when the plugin loads.
local function source_plugin()
  vim.g.loaded_hali = nil
  dofile(H.root .. "/plugin/hali.lua")
end

describe("a Neovim below 0.12", function()
  local watch

  before_each(function()
    H.reset()
    H.setup()
    watch = H.watch_spawns()
    H.stub_has("nvim-0.12")
    source_plugin()
    -- Loading the plugin may say something; the specs below count what the use says.
    H.notes = {}
  end)
  after_each(function()
    watch.restore()
    H.restore_has()
    source_plugin()
    H.cleanup()
  end)

  it("still defines :Hali", function()
    assert.equal(2, vim.fn.exists(":Hali"))
  end)

  for _, subcommand in ipairs({ "find", "concepts", "types", "related", "info" }) do
    it(":Hali " .. subcommand .. " gives the ERROR and spawns nothing", function()
      H.serve({ stdout = "cli_find__find_json" })
      H.edit(H.tmpdir() .. "/r1.txt")
      local ok, err = pcall(vim.cmd, "Hali " .. subcommand)
      assert.is_true(ok, tostring(err))
      assert.equal(MESSAGE, H.wait_note(ERROR, 3000))
      H.settle(300)
      assert.same({}, H.argv_lines())
      assert.same({}, watch.spawned())
      assert.is_false(H.picker_open())
      assert.same({}, H.hali_floats())
      assert.equal("", vim.v.errmsg)
      assert.equal(1, #H.notes)
    end)
  end

  it("gives the ERROR, not a usage message, for an unknown subcommand", function()
    local ok, err = pcall(vim.cmd, "Hali nonsense")
    assert.is_true(ok, tostring(err))
    assert.equal(MESSAGE, H.wait_note(ERROR, 3000))
    assert.equal(1, #H.notes)
  end)

  it("gives the ERROR from setup(), with no Lua error", function()
    local ok, err = pcall(require("hali").setup, { cmd = H.fake })
    assert.is_true(ok, tostring(err))
    assert.equal(MESSAGE, H.wait_note(ERROR, 3000))
    assert.same({}, watch.spawned())
  end)

  it("gives the ERROR from setup(), even for options the validation would refuse", function()
    local ok, err = pcall(require("hali").setup, { max_results = "x" })
    assert.is_true(ok, tostring(err))
    assert.equal(MESSAGE, H.wait_note(ERROR, 3000))
  end)

  it("names the version it runs on", function()
    pcall(require("hali").setup, {})
    local text = H.wait_note(ERROR, 3000)
    assert.is_truthy(vim.startswith(text, "hali: hali.nvim needs Neovim 0.12 or later; this is "))
    assert.matches("%d+%.%d+%.%d+", text)
  end)
end)

describe("Neovim 0.12 or later", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  it("sources the plugin and runs setup() without the version error", function()
    source_plugin()
    H.setup()
    assert.equal(2, vim.fn.exists(":Hali"))
    assert.equal("", H.notes_text(ERROR))
    H.serve({ stdout = "cli_find__find_json" })
    vim.cmd("Hali find")
    H.wait_for_picker(2)
    assert.equal("", H.notes_text(ERROR))
  end)
end)
