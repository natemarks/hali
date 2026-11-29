-- #32 goal map 7: `doc/hali.txt`, the Vim help file. It must pass `:helptags`, carry the tags the
-- contract lists, link only to tags that exist, and name what the user needs: the keymap
-- suggestions of spec §10.4, `:checkhealth hali`, `vim.ui.select`, Neovim 0.12, and that
-- `hali add` is never run by the plugin. `doc/tags` is generated, never committed.
local H = require("spec.helpers")

local DOC = H.root .. "/doc/hali.txt"

-- Every tag the help file defines, as `*tag*`.
local REQUIRED = {
  "hali",
  "hali.txt",
  ":Hali",
  ":Hali-find",
  ":Hali-concepts",
  ":Hali-types",
  ":Hali-related",
  ":Hali-info",
  "hali-actions",
  "hali-setup",
  "hali-config",
  "hali-install",
  "hali-telescope",
  "hali-fallback",
  "hali-health",
  "hali-keymaps",
  "hali-security",
}

local function doc_text()
  assert.equal(1, vim.fn.filereadable(DOC), "cannot read " .. DOC)
  return table.concat(vim.fn.readfile(DOC), "\n")
end

--- `:helptags` over a copy of doc/ in a temporary directory (the checkout is never written to);
--- the set of tags it wrote.
local function generated_tags()
  local dir = H.tmpdir() .. "/doc"
  vim.fn.mkdir(dir, "p")
  H.write(dir .. "/hali.txt", doc_text() .. "\n")
  local ok, err = pcall(vim.cmd, "helptags " .. vim.fn.fnameescape(dir))
  assert(ok, "helptags failed: " .. tostring(err))
  assert.equal(1, vim.fn.filereadable(dir .. "/tags"), "helptags wrote no tags file")
  local tags = {}
  for _, line in ipairs(vim.fn.readfile(dir .. "/tags")) do
    local tag, file = line:match("^([^\t]+)\t([^\t]+)\t")
    assert(tag, "a bad line in the tags file: " .. line)
    assert.equal("hali.txt", file)
    tags[tag] = true
  end
  return tags
end

describe("doc/hali.txt", function()
  it("passes :helptags without an error", function()
    assert.is_truthy(next(generated_tags()))
  end)

  it("starts with its own tag", function()
    assert.matches("^%*hali%.txt%*", vim.fn.readfile(DOC)[1])
  end)

  it("defines a tag for the plugin, every command, the actions and each section", function()
    local tags = generated_tags()
    local missing = {}
    for _, tag in ipairs(REQUIRED) do
      if not tags[tag] then
        table.insert(missing, tag)
      end
    end
    assert.same({}, missing)
  end)

  it("links only to tags that exist", function()
    local tags = generated_tags()
    local links, broken = 0, {}
    for target in doc_text():gmatch("|([^|%s]+)|") do
      if target:match("^:?[Hh]ali") then
        links = links + 1
        if not tags[target] then
          table.insert(broken, target)
        end
      end
    end
    assert.same({}, broken)
    assert.is_true(links >= 10, "only " .. links .. " |hali…| links: is the doc cross-linked?")
  end)

  it("names each keymap suggestion of spec 10.4, with its which-key desc", function()
    local text = doc_text()
    for _, pair in ipairs({
      { "<leader>of", "[O]ntology [F]ind" },
      { "<leader>oc", "[O]ntology [C]oncepts" },
      { "<leader>ot", "[O]ntology [T]ypes" },
      { "<leader>or", "[O]ntology [R]elated" },
      { "<leader>oi", "[O]ntology [I]nfo" },
    }) do
      assert.is_truthy(text:find(pair[1], 1, true), "no " .. pair[1])
      assert.is_truthy(text:find(pair[2], 1, true), "no " .. pair[2])
    end
    assert.is_truthy(text:find("<leader>o", 1, true))
    assert.is_truthy(text:find("[O]ntology", 1, true))
  end)

  it("says the plugin sets no keymaps of its own", function()
    local collapsed = doc_text():gsub("%s+", " "):lower()
    assert.is_truthy(
      collapsed:find("no default keymaps", 1, true)
        or collapsed:find("no keymaps", 1, true)
        or collapsed:find("sets no keymap", 1, true),
      "the doc does not say there are no default keymaps"
    )
  end)

  it("names :checkhealth hali, vim.ui.select and Neovim 0.12", function()
    local collapsed = doc_text():gsub("%s+", " ")
    assert.is_truthy(collapsed:find(":checkhealth hali", 1, true))
    assert.is_truthy(collapsed:find("vim.ui.select", 1, true))
    assert.is_truthy(collapsed:find("Neovim 0.12", 1, true))
  end)

  it("names the optional plugins and the two install lines", function()
    local text = doc_text()
    assert.is_truthy(text:find("telescope.nvim", 1, true))
    assert.is_truthy(text:find("lazy.nvim", 1, true))
    assert.is_truthy(text:find("vim.pack", 1, true))
    assert.is_truthy(text:find('{ "natemarks/hali", version = "*" }', 1, true))
    assert.is_truthy(text:find('vim.version.range("0.x")', 1, true))
  end)

  it("names the calls it runs, and says the plugin never runs hali add", function()
    local collapsed = doc_text():gsub("%s+", " ")
    for _, call in ipairs({ "hali describe", "hali find", "hali show" }) do
      assert.is_truthy(collapsed:find(call, 1, true), "no " .. call)
    end
    -- "never" within 30 characters of `hali add`, in either order.
    local plain = collapsed:gsub("`", "")
    local found = false
    local from = 1
    while true do
      local at = plain:find("hali add", from, true)
      if at == nil then
        break
      end
      for never in plain:gmatch("()never") do
        if math.abs(never - at) <= 30 then
          found = true
        end
      end
      from = at + 1
    end
    assert.is_true(found, "the doc does not say the plugin never runs `hali add`")
  end)

  it("names the actions of the fallback menu", function()
    local collapsed = doc_text():gsub("%s+", " ")
    for _, action in ipairs({
      "open in a vertical split",
      "open in a split",
      "open in a tab",
      "open with the system opener",
      "yank the path",
    }) do
      assert.is_truthy(collapsed:find(action, 1, true), "no " .. action)
    end
  end)

  it("names the config options and their defaults", function()
    local text = doc_text()
    assert.is_truthy(text:find("max_results", 1, true))
    assert.is_truthy(text:find("5000", 1, true))
    assert.is_truthy(text:find('cmd = "hali"', 1, true))
  end)

  it("is not shipped with a generated doc/tags", function()
    local ignore = table.concat(vim.fn.readfile(H.root .. "/.gitignore"), "\n")
    assert.is_truthy(ignore:find("doc/tags", 1, true), ".gitignore lacks doc/tags")
  end)
end)
