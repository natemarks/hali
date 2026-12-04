-- #31 goal map 7a-7b: with the vocabulary pickers and `:Hali related`, the plugin still only
-- runs the five calls of spec 10.4 and never a mutating hali command.
local H = require("spec.helpers")

local TAGS = "cli_find__find_tag_json"
local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local TYPES_DESCRIBE = "cli_type__describe_types_json"
local FIND_TYPE = "cli_type__find_type_json"
local EMPTY_DESCRIBE = "cli_describe__describe_json_empty"
local EMPTY_FIND = "cli_find__find_json_empty"
local TRUNCATED_FIND = "cli_find__find_json_truncated"
local UNKNOWN_CONCEPT = "cli_tag__unknown_concept_json_envelope"
local UNKNOWN_TYPE = "cli_type__unknown_type_json_envelope"
local LOCKED = "cli_lock__store_locked_json_envelope"
local RELATIONS = "cli_relation__show_relations_json"
local INFO, WARN, ERROR = vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR

local KEYS = { "<CR>", "<C-v>", "<C-x>", "<C-t>", "<C-o>", "<C-y>" }
local DESCRIBE_LINE = "describe\t--json"
local TAG_PREFIX = H.FIND_LINE .. "\t--tag="
local TYPE_PREFIX = H.FIND_LINE .. "\t--type="

local TAGS_ROWS = {
  "animal",
  "  bird",
  "  mammal",
  "    dog",
  "pet",
  "  dog",
  "plant",
  "loop a  #loop-a",
  "  loop b  #loop-b",
}

describe("the read-only guarantee with the vocabulary pickers", function()
  before_each(function()
    H.reset()
  end)
  after_each(function()
    H.cleanup()
  end)

  it("sends only the five calls from every entry point, key, preview and failure", function()
    H.wide()
    H.setup()
    require("telescope").load_extension("hali")

    -- What was asked of the plugin, to compare with what reached the CLI.
    local calls = { describe = 0, find = 0, tag = {}, type = {}, show = {} }
    local allowed_refs = {}
    local function serve_show(record)
      H.route({ sub = "show", ref = record.id, resource = H.show_resource(record) })
      allowed_refs[record.id] = true
    end

    local tag_records = H.records(TAGS)
    local type_records = H.records(FIND_TYPE)
    local related = H.snap_json(RELATIONS).resource.relations
    --- Forget every route, then answer `show` for every Resource a preview may ask about.
    local function fresh()
      H.clear_routes()
      for _, list in ipairs({ tag_records, type_records }) do
        for _, record in ipairs(list) do
          serve_show(record)
        end
      end
      for _, relation in ipairs(related) do
        serve_show(relation.resource)
      end
    end
    fresh()

    local function concepts()
      calls.describe = calls.describe + 1
      vim.cmd("Hali concepts")
    end
    local function types()
      calls.describe = calls.describe + 1
      vim.cmd("Hali types")
    end
    --- Select a row and press a key; the key sends a find with the row's id.
    local function choose(picker, text, key, flag, id)
      H.select_row(picker, text)
      H.press(key)
      if id then
        table.insert(calls[flag], id)
      end
    end
    --- Walk every entry of a Resource picker (each preview), then press `key` on the last.
    local function walk_and_press(picker, records, key)
      for _, record in ipairs(records) do
        H.select(picker, record.id)
        H.wait_preview(picker, record.title)
        -- The pending card already shows the title, and the next selection kills the `show`
        -- before it starts: on a slow runner the fake never logged it. Wait for the call.
        H.wait_shown(record.id)
      end
      H.select(picker, records[#records].id)
      H.press(key)
    end

    -- 1. Concepts: every row selected (no preview, no show), then every key on a Resource.
    H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
    H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS })
    H.route({ sub = "find", ref = "--tag=dog", stdout = TAGS })
    for _, key in ipairs(KEYS) do
      H.reset_ui()
      concepts()
      local picker = H.wait_for_picker(9)
      for _, text in ipairs(TAGS_ROWS) do
        H.select_row(picker, text)
      end
      choose(picker, "  mammal", "<CR>", "tag", "mammal")
      picker = H.wait_for_picker(3)
      walk_and_press(picker, tag_records, key)
    end
    H.reset_ui()
    concepts()
    choose(H.wait_for_picker(9), "  dog", "<CR>", "tag", "dog")
    H.wait_for_picker(3)

    -- 2. Types.
    fresh()
    H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
    H.route({ sub = "find", ref = "--type=Document", stdout = FIND_TYPE })
    for _, key in ipairs({ "<CR>", "<C-y>", "<C-o>" }) do
      H.reset_ui()
      types()
      local picker = H.wait_for_picker(10)
      choose(picker, "Document", "<CR>", "type", "Document")
      picker = H.wait_for_picker(2)
      walk_and_press(picker, type_records, key)
    end

    -- 3. Related, with a preview of every entry and a key on one.
    fresh()
    local path = H.edit(H.tmpdir() .. "/r1.txt")
    H.route({ sub = "show", ref = path, stdout = RELATIONS })
    allowed_refs[path] = true
    for _, key in ipairs({ "<CR>", "<C-y>" }) do
      H.reset_ui()
      vim.cmd("edit " .. vim.fn.fnameescape(path))
      table.insert(calls.show, path)
      vim.cmd("Hali related")
      local picker = H.wait_for_picker(4)
      for i = 1, 4 do
        picker:set_selection(picker:get_row(i))
        H.wait_shown(related[i].resource.id)
      end
      H.select(picker, related[1].resource.id)
      H.press(key)
    end
    H.reset_ui()
    vim.cmd("edit " .. vim.fn.fnameescape(path))
    table.insert(calls.show, path)
    vim.cmd("Telescope hali related")
    H.wait_for_picker(4)

    -- 4. The plain find, and the Telescope entry points for the vocabulary.
    fresh()
    H.serve({ stdout = TAGS })
    H.reset_ui()
    calls.find = calls.find + 1
    vim.cmd("Hali find")
    H.wait_for_picker(3)
    fresh()
    H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
    H.reset_ui()
    calls.describe = calls.describe + 1
    vim.cmd("Telescope hali concepts")
    H.wait_for_picker(9)
    fresh()
    H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
    H.reset_ui()
    calls.describe = calls.describe + 1
    vim.cmd("Telescope hali types")
    H.wait_for_picker(10)

    -- 5. Answers that are not a list: empty, truncated, an error envelope, a locked store.
    local function vocabulary_failure(kind, describe_golden, find_answer, level)
      fresh()
      H.reset_ui()
      H.route({ sub = "describe", stdout = describe_golden })
      local picker, text, id, flag
      if kind == "concepts" then
        concepts()
        picker, text, id, flag = H.wait_for_picker(9), "  mammal", "mammal", "tag"
        H.route({
          sub = "find",
          ref = "--tag=mammal",
          stdout = find_answer[1],
          stderr = find_answer[2],
          exit = find_answer[3],
        })
      else
        types()
        picker, text, id, flag = H.wait_for_picker(10), "Document", "Document", "type"
        H.route({
          sub = "find",
          ref = "--type=Document",
          stdout = find_answer[1],
          stderr = find_answer[2],
          exit = find_answer[3],
        })
      end
      choose(picker, text, "<CR>", flag, id)
      H.wait_note(level, 3000)
    end
    vocabulary_failure("concepts", TAGS_DESCRIBE, { EMPTY_FIND }, INFO)
    vocabulary_failure("concepts", TAGS_DESCRIBE, { TRUNCATED_FIND }, WARN)
    vocabulary_failure("concepts", TAGS_DESCRIBE, { nil, UNKNOWN_CONCEPT, 1 }, ERROR)
    vocabulary_failure("types", TYPES_DESCRIBE, { EMPTY_FIND }, INFO)
    vocabulary_failure("types", TYPES_DESCRIBE, { nil, UNKNOWN_TYPE, 1 }, ERROR)
    for _, answer in ipairs({
      { stdout = EMPTY_DESCRIBE, level = INFO },
      { stderr = LOCKED, exit = 3, level = ERROR },
    }) do
      for _, open in ipairs({ concepts, types }) do
        fresh()
        H.reset_ui()
        H.route({
          sub = "describe",
          stdout = answer.stdout,
          stderr = answer.stderr,
          exit = answer.exit,
        })
        open()
        H.wait_note(answer.level, 3000)
      end
    end

    -- 6. Ids from a hand-edited store: a dash, an equals sign, a space, and a NUL.
    fresh()
    H.reset_ui()
    local odd = { "-x", "a=b", "has space" }
    local nodes = {}
    for _, id in ipairs(odd) do
      table.insert(nodes, H.concept(id, "label " .. id, {}))
      H.route({ sub = "find", ref = "--tag=" .. id, stdout = TAGS })
    end
    table.insert(nodes, H.concept("a\0b", "nul", {}))
    H.route({ sub = "describe", stdout_text = H.describe(nodes) })
    for _, id in ipairs(odd) do
      H.reset_ui()
      concepts()
      choose(H.wait_for_picker(4), "label " .. id .. "  #" .. id, "<CR>", "tag", id)
      H.wait_for_picker(3)
    end
    H.reset_ui()
    concepts()
    local picker = H.wait_for_picker(4)
    H.select_row(picker, "nul  #a\\u{0}b")
    H.press("<CR>")
    assert.is_true(vim.wait(3000, function()
      return #H.notes > 0
    end, 20))
    H.settle(400)
    H.cleanup()

    -- Every line is one of the five shapes, and the counts are the calls that were made.
    local expected_tags, expected_types = {}, {}
    for _, id in ipairs(calls.tag) do
      expected_tags[TAG_PREFIX .. id] = (expected_tags[TAG_PREFIX .. id] or 0) + 1
    end
    for _, id in ipairs(calls.type) do
      expected_types[TYPE_PREFIX .. id] = (expected_types[TYPE_PREFIX .. id] or 0) + 1
    end
    local seen = { describe = 0, find = 0, tag = {}, type = {}, show = {} }
    for _, line in ipairs(H.argv_lines()) do
      assert.is_nil(line:find("^add"), line)
      if line == DESCRIBE_LINE then
        seen.describe = seen.describe + 1
      elseif line == H.FIND_LINE then
        seen.find = seen.find + 1
      elseif vim.startswith(line, TAG_PREFIX) then
        assert.is_not_nil(expected_tags[line], "a find nobody asked for: " .. line)
        seen.tag[line] = (seen.tag[line] or 0) + 1
      elseif vim.startswith(line, TYPE_PREFIX) then
        assert.is_not_nil(expected_types[line], "a find nobody asked for: " .. line)
        seen.type[line] = (seen.type[line] or 0) + 1
      elseif vim.startswith(line, "show\t--json\t--\t") then
        local ref = line:sub(#"show\t--json\t--\t" + 1)
        assert.is_true(allowed_refs[ref] == true, "a show nobody served: " .. line)
        seen.show[ref] = (seen.show[ref] or 0) + 1
      else
        error("an unexpected call: " .. vim.inspect(line))
      end
    end
    assert.equal(calls.describe, seen.describe, "describe calls")
    assert.equal(calls.find, seen.find, "plain find calls")
    assert.same(expected_tags, seen.tag)
    assert.same(expected_types, seen.type)
    local explicit = {}
    for _, ref in ipairs(calls.show) do
      explicit[ref] = (explicit[ref] or 0) + 1
    end
    for ref, count in pairs(explicit) do
      assert.equal(count, seen.show[ref], "show calls for the buffer " .. ref)
    end
    -- The previews asked show for every Resource id that was walked.
    for _, record in ipairs(tag_records) do
      assert.is_true((seen.show[record.id] or 0) >= 1, "no show for " .. record.id)
    end
    assert.is_true(calls.describe >= 15, "only " .. calls.describe .. " describe calls")
  end)

  describe("the source (7b)", function()
    local function sources()
      local files = vim.fn.glob(H.root .. "/lua/**/*.lua", false, true)
      vim.list_extend(files, vim.fn.glob(H.root .. "/plugin/*.lua", false, true))
      return files
    end

    local function read(path)
      return table.concat(vim.fn.readfile(path), "\n")
    end

    it("has tree.lua, and it needs no Telescope", function()
      local path = H.root .. "/lua/hali/tree.lua"
      assert.is_equal(1, vim.fn.filereadable(path), path .. " is missing")
      local text = read(path)
      assert.is_nil(text:find("require%s*%(?%s*[\"']telescope"), path .. " requires telescope")
      assert.is_nil(text:find("hali.pickers", 1, true), path .. " requires hali.pickers")
    end)

    it("never names find's --related-to, --exact or --via", function()
      for _, path in ipairs(sources()) do
        local text = read(path)
        for _, flag in ipairs({ "--related-to", "--exact", "--via" }) do
          assert.is_nil(text:find(flag, 1, true), path .. " names " .. flag)
        end
      end
    end)
  end)
end)
