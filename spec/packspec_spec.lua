-- #32 goal map 5: the root `lazy.lua` is a lazy.nvim packspec: data only, for `natemarks/hali`,
-- with `opts = {}` and Telescope as an optional dependency. It has no `cmd`, `event` or `keys`:
-- lazy-loading would hide `:checkhealth hali` and the Telescope extension until the first
-- `:Hali`.
local H = require("spec.helpers")

--- The plugin spec the file returns: the file may return the spec or a list of one spec.
local function load_spec()
  local path = H.root .. "/lazy.lua"
  assert.equal(1, vim.fn.filereadable(path), "cannot open " .. path)
  local returned = dofile(path)
  assert.equal("table", type(returned), "lazy.lua must return a table")
  if type(returned[1]) == "string" then
    return returned
  end
  assert.equal(1, #returned, "lazy.lua must hold exactly one plugin spec")
  assert.equal("table", type(returned[1]))
  return returned[1]
end

describe("lazy.lua", function()
  it("is a spec for natemarks/hali", function()
    assert.equal("natemarks/hali", load_spec()[1])
  end)

  it("sets opts to an empty table, so lazy.nvim calls setup({})", function()
    local spec = load_spec()
    assert.equal("table", type(spec.opts))
    assert.same({}, spec.opts)
  end)

  it("declares Telescope as an optional dependency, and nothing else", function()
    local deps = load_spec().dependencies
    assert.equal("table", type(deps))
    assert.equal(1, #deps)
    local telescope = deps[1]
    assert.equal("table", type(telescope), "the dependency must be a spec with optional = true")
    assert.equal("nvim-telescope/telescope.nvim", telescope[1])
    assert.is_true(telescope.optional)
  end)

  it("has no cmd, event, keys, ft or lazy: the plugin loads at startup", function()
    local spec = load_spec()
    for _, key in ipairs({ "cmd", "event", "keys", "ft", "lazy" }) do
      assert.is_nil(spec[key], "lazy.lua sets " .. key)
    end
  end)

  it("pins no version: the user's own spec chooses it", function()
    local spec = load_spec()
    for _, key in ipairs({ "version", "tag", "branch", "commit", "pin" }) do
      assert.is_nil(spec[key], "lazy.lua sets " .. key)
    end
  end)

  it("is plain data: loading it starts nothing", function()
    local watch = H.watch_spawns()
    local ok, err = pcall(load_spec)
    local spawned = watch.spawned()
    watch.restore()
    assert.is_true(ok, tostring(err))
    assert.same({}, spawned)
    assert.is_nil(package.loaded["lazy"])
  end)

  it("returns the same data each time", function()
    assert.same(load_spec(), load_spec())
  end)
end)
