-- #31 post-settle hardening (security re-check): the tree's step budget, find shapes, the late
-- answer autocmd, label-less nodes, alt-label work and the indent cap.
local H = require("spec.helpers")
local tree = require("hali.tree")
local ERROR = vim.log.levels.ERROR

local function seconds(f)
  local start = vim.uv.hrtime()
  local a, b = f()
  return (vim.uv.hrtime() - start) / 1e9, a, b
end

describe("tree work bound (A1)", function()
  it("cuts a hub-and-chain graph quickly with the truncated flag", function()
    -- The chain a1..a5000 (each also under H), b1..b2500 under a5000, H under every b_j. No
    -- node is a root, so the walk starts at a1: H is entered 2500 times with every a_i on the
    -- path, and each of its 5000 children is skipped for no row.
    local nodes = {}
    for i = 1, 5000 do
      table.insert(nodes, H.concept("a" .. i, "a" .. i, { i > 1 and ("a" .. (i - 1)) or "H", "H" }))
    end
    for j = 1, 2500 do
      table.insert(nodes, H.concept("b" .. j, "b" .. j, { "a5000" }))
    end
    local hub = {}
    for j = 1, 2500 do
      table.insert(hub, "b" .. j)
    end
    table.insert(nodes, H.concept("H", "H", hub))
    local took, rows, truncated = seconds(function()
      return tree.rows(nodes, "broader")
    end)
    assert.is_true(truncated)
    assert.is_true(#rows <= tree.MAX_ROWS)
    assert.is_true(took < 0.5, "took " .. took .. " s")
  end)

  it("keeps the exact rows of a 12,000 chain, a diamond and a cycle", function()
    local chain = { H.concept("c1", "c1", {}) }
    for i = 2, 12000 do
      chain[i] = H.concept("c" .. i, "c" .. i, { "c" .. (i - 1) })
    end
    local rows, truncated = tree.rows(chain, "broader")
    assert.is_true(truncated)
    assert.equal(tree.MAX_ROWS, #rows)
    assert.equal(tree.MAX_ROWS - 1, rows[#rows].depth)

    local diamond = {
      H.concept("r", "r", {}),
      H.concept("x", "x", { "r" }),
      H.concept("y", "y", { "r" }),
      H.concept("z", "z", { "x", "y" }),
    }
    local drows, dcut = tree.rows(diamond, "broader")
    assert.is_false(dcut)
    local ids = {}
    for _, row in ipairs(drows) do
      table.insert(ids, row.node.id .. row.depth)
    end
    assert.same({ "r0", "x1", "z2", "y1", "z2" }, ids)

    local cycle = { H.concept("p", "p", { "q" }), H.concept("q", "q", { "p" }) }
    local crows, ccut = tree.rows(cycle, "broader")
    assert.is_false(ccut)
    assert.equal(2, #crows)
  end)
end)

describe("a node with no label (finding 5)", function()
  it("is matchable by its id", function()
    local node = { id = "only-id", alt_labels = { "alt" }, broader = {} }
    local ordinal = tree.ordinal(node)
    assert.matches("only-id", ordinal, 1, true)
    assert.matches("alt", ordinal, 1, true)
  end)
end)

describe("alt labels past the ordinal cap (finding 7)", function()
  it("are not copied", function()
    local alts = {}
    for k = 1, 1000000 do
      alts[k] = "alt" .. k
    end
    local took = seconds(function()
      for n = 1, 50 do
        local node = { id = "n" .. n, label = "n" .. n, alt_labels = alts, broader = {} }
        assert.is_true(#tree.ordinal(node) <= 2000)
      end
    end)
    assert.is_true(took < 0.2, "took " .. took .. " s")
  end)

  it("stops at the cap with a huge number of alt labels", function()
    local alts = {}
    for k = 1, 1000000 do
      alts[k] = "alt" .. k
    end
    local node = { id = "n", label = "n", alt_labels = alts, broader = {} }
    local took = seconds(function()
      tree.ordinal(node)
    end)
    assert.is_true(took < 0.05, "took " .. took .. " s")
  end)
end)

describe("the indent cap (finding 4)", function()
  it("stops growing at 20 levels, the depth staying exact", function()
    local node = H.concept("n", "n", {})
    local line20 = tree.line({ node = node, depth = 20 }, "concept")
    local line500 = tree.line({ node = node, depth = 500 }, "concept")
    assert.equal(("  "):rep(20) .. "n", line20:sub(1, 41))
    assert.equal(line20, line500)
    assert.equal("  n", (tree.line({ node = node, depth = 1 }, "concept")))
  end)
end)

describe("find shapes (A4)", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  local function find(stdout_text)
    H.route({ sub = "find", stdout_text = stdout_text })
    local got = { n = 0 }
    require("hali.cli").run({ "find" }, function(...)
      got.n = got.n + 1
      got.err, got.data = ...
    end)
    assert.is_true(vim.wait(5000, function()
      return got.n > 0
    end, 20))
    return got
  end

  local record = '{"id":"i","path":"p","title":"t"}'
  local bad = {
    '{"schema_version":1,"truncated":true,"total":null,"results":[]}',
    '{"schema_version":1,"results":["x",5]}',
    '{"schema_version":1,"results":[{"id":1,"path":"p","title":"t"}]}',
    '{"schema_version":1,"results":[{"id":"i","path":"p"}]}',
    '{"schema_version":1,"results":[],"truncated":"yes"}',
    '{"schema_version":1,"results":[],"total":-1}',
    '{"schema_version":1,"results":[],"total":1.5}',
  }
  for _, text in ipairs(bad) do
    it("rejects " .. text, function()
      local got = find(text .. "\n")
      assert.matches("not a find result", got.err, 1, true)
      assert.is_nil(got.data)
    end)
  end

  it("accepts a well-formed answer", function()
    local got =
      find('{"schema_version":1,"results":[' .. record .. '],"total":1,"truncated":false}\n')
    assert.is_nil(got.err)
  end)

  it("accepts the real goldens", function()
    for _, name in ipairs({
      "cli_find__find_json",
      "cli_find__find_tag_json",
      "cli_find__find_json_truncated",
      "cli_find__find_json_empty",
    }) do
      H.clear_routes()
      local got = find(vim.json.encode(H.snap_json(name)) .. "\n")
      assert.is_nil(got.err, name)
    end
  end)

  it("gives an ERROR and no picker through :Hali find", function()
    H.route({
      sub = "find",
      stdout_text = '{"schema_version":1,"truncated":true,"total":null,"results":[]}\n',
    })
    vim.cmd("Hali find")
    assert.matches("not a find result", H.wait_note(ERROR, 3000), 1, true)
    assert.is_false(H.picker_open())
  end)
end)

describe("the late-answer autocmd (A3)", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  --- The autocmds that hali/vocab.lua made.
  local function ours()
    local found = {}
    for _, event in ipairs({ "BufEnter", "WinEnter", "TabEnter" }) do
      for _, au in ipairs(vim.api.nvim_get_autocmds({ event = event })) do
        local source = type(au.callback) == "function" and debug.getinfo(au.callback, "S").source
          or ""
        if
          source:find("hali/vocab.lua", 1, true) or (au.command or ""):find("vocab.lua", 1, true)
        then
          table.insert(found, au)
        end
      end
    end
    return found
  end

  local function choose(find_route)
    H.route({
      sub = "describe",
      stdout_text = H.describe({ H.concept("c", "c", {}) }, {}),
    })
    H.route(vim.tbl_extend("force", { sub = "find" }, find_route))
    vim.cmd("Hali concepts")
    local picker = H.wait_for_picker(1)
    H.select_row(picker, "c")
    H.press("<CR>")
    assert.is_true(vim.wait(3000, function()
      return not H.picker_open()
    end, 20))
  end

  local empty = vim.json.encode({ schema_version = 1, results = {}, total = 0, truncated = false })

  it("is deleted after the user moved on", function()
    choose({ stdout_text = empty .. "\n", sleep = 0.3 })
    vim.cmd("enew")
    H.settle(800)
    assert.equal(0, #ours())
  end)

  it("is deleted after an answer", function()
    choose({ stdout_text = empty .. "\n" })
    H.settle(500)
    assert.equal(0, #ours())
  end)

  it("is deleted after an error", function()
    choose({ stdout_text = "not json\n" })
    H.wait_note(ERROR, 3000)
    assert.equal(0, #ours())
  end)

  it("does not throw when :autocmd! ran while find was in flight", function()
    choose({ stdout_text = empty .. "\n", sleep = 0.3 })
    vim.cmd("autocmd!")
    vim.v.errmsg = ""
    H.settle(800)
    assert.equal("", vim.v.errmsg)
    assert.equal("", H.notes_text(ERROR))
    assert.equal(0, #ours())
  end)
end)
