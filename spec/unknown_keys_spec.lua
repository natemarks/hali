-- #239 goal map 5-6: adding a JSON key keeps `schema_version` 1 (spec §9.3), so the plugin must
-- ignore keys it does not know, in every object of a describe, find or show result and of an
-- error envelope. Each golden CLI answer is served twice, as recorded and with extra keys in
-- every object, and the plugin must behave the same.
local H = require("spec.helpers")

local DESCRIBE = "cli_find__describe_tags_json"
local TYPES = "cli_type__describe_types_json"
local FIND = "cli_find__find_tag_json"
local SHOW = "cli_resource__show_json"
local RELATIONS = "cli_relation__show_relations_json"
local LOCKED = "cli_lock__store_locked_json_envelope"
local UNKNOWN_CONCEPT = "cli_tag__unknown_concept_json_envelope"
local UNKNOWN_RESOURCE = "cli_resource__show_unknown_resource_json_envelope"
local ERROR, INFO = vim.log.levels.ERROR, vim.log.levels.INFO

local EXTRA = "zz_added"

local function is_object(v)
  return type(v) == "table" and (not vim.islist(v) or (next(v) == nil and getmetatable(v) ~= nil))
end

--- A copy of decoded JSON with a string, a null and a nested-object key added to every object.
local function widen(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for k, v in pairs(value) do
    out[k] = widen(v)
  end
  if is_object(value) then
    out[EXTRA] = "new"
    out[EXTRA .. "_null"] = vim.NIL
    out[EXTRA .. "_object"] = { id = 1, list = { { path = 2 } } }
  end
  return out
end

--- `value` without the added keys.
local function narrow(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for k, v in pairs(value) do
    if type(k) ~= "string" or not vim.startswith(k, EXTRA) then
      out[k] = narrow(v)
    end
  end
  return out
end

--- Every object in `value` carries the extra key.
local function assert_widened(value, where)
  if type(value) ~= "table" then
    return
  end
  if not vim.islist(value) then
    assert.equal("new", value[EXTRA], where .. " lost the extra key")
  end
  for k, v in pairs(value) do
    if type(k) ~= "string" or not vim.startswith(k, EXTRA) then
      assert_widened(v, where .. "." .. tostring(k))
    end
  end
end

local function recorded(name)
  return vim.json.encode(H.snap_json(name)) .. "\n"
end

local function widened(name)
  return vim.json.encode(widen(H.snap_json(name))) .. "\n"
end

--- Run `cli.run(args)` and wait for `on_done`: `{ n, err, data, envelope }`.
local function run(args)
  local got = { n = 0 }
  require("hali.cli").run(args, function(err, data, envelope)
    got.n = got.n + 1
    got.err, got.data, got.envelope = err, data, envelope
  end)
  local ok = vim.wait(5000, function()
    return got.n > 0
  end, 20)
  assert(ok, "on_done was never called for " .. vim.inspect(args))
  return got
end

--- The entry texts of the picker `command` opens over the answer `body`.
local function picker_texts(command, body)
  H.reset_ui()
  H.serve({ stdout_text = body })
  vim.cmd(command)
  local texts = H.displays(H.wait_for_picker())
  assert.equal("", H.notes_text(ERROR))
  return texts
end

--- The lines of the `:Hali info` card over the answer `body`.
local function card_lines(path, body)
  H.reset_ui()
  H.edit(path)
  H.serve({ stdout_text = body })
  vim.cmd("Hali info")
  local ok = vim.wait(5000, function()
    return H.notes_text(ERROR) ~= "" or #H.hali_floats() > 0
  end, 20)
  assert.equal("", H.notes_text(ERROR))
  assert(ok, "no card opened")
  local _, buf = H.hali_float()
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe("keys the plugin does not know", function()
  before_each(function()
    H.reset()
    H.setup()
  end)
  after_each(function()
    H.cleanup()
  end)

  describe("in a result (5)", function()
    for _, case in ipairs({
      { args = { "describe" }, golden = DESCRIBE },
      { args = { "describe" }, golden = TYPES },
      { args = { "find" }, golden = FIND },
      { args = { "show", "/TMP/files/notes.txt" }, golden = SHOW },
      { args = { "show", "/TMP/files/notes.txt" }, golden = RELATIONS },
    }) do
      it("cli.run accepts them at every level of " .. case.golden, function()
        H.serve({ stdout_text = widened(case.golden) })
        local got = run(case.args)
        assert.is_nil(got.err)
        assert.equal(1, got.data.schema_version)
        assert_widened(got.data, case.golden)
        assert.same(H.snap_json(case.golden), narrow(got.data))
      end)
    end

    for _, case in ipairs({
      { command = "Hali find", golden = FIND },
      { command = "Hali concepts", golden = DESCRIBE },
      { command = "Hali types", golden = TYPES },
    }) do
      it(":" .. case.command .. " lists the same entries", function()
        local expected = picker_texts(case.command, recorded(case.golden))
        assert.is_true(#expected > 0)
        assert.same(expected, picker_texts(case.command, widened(case.golden)))
      end)
    end

    it(":Hali related lists the same entries", function()
      H.edit(H.tmpdir() .. "/r1.txt")
      local buf = vim.api.nvim_get_current_buf()
      local path = vim.api.nvim_buf_get_name(buf)
      local function related(body)
        H.reset_ui()
        H.edit(path)
        H.serve({ stdout_text = body })
        vim.cmd("Hali related")
        local texts = H.displays(H.wait_for_picker(4))
        assert.equal("", H.notes_text(ERROR))
        return texts
      end
      assert.same(related(recorded(RELATIONS)), related(widened(RELATIONS)))
    end)

    for _, golden in ipairs({ SHOW, RELATIONS }) do
      it(":Hali info draws the same card for " .. golden, function()
        local path = H.tmpdir() .. "/card.txt"
        local expected = card_lines(path, recorded(golden))
        assert.same(expected, card_lines(path, widened(golden)))
      end)
    end
  end)

  describe("in an error envelope (6)", function()
    for _, case in ipairs({
      { golden = LOCKED, exit = 3, shows = "store lock" },
      { golden = UNKNOWN_CONCEPT, exit = 1, shows = "Suggested command: " },
    }) do
      it("shows " .. case.golden .. " as before", function()
        H.serve({ stderr_text = recorded(case.golden), exit = case.exit })
        local expected = run({ "find" }).err
        assert.matches(case.shows, expected, 1, true)

        H.serve({ stderr_text = widened(case.golden), exit = case.exit })
        local got = run({ "find" })
        assert.equal(expected, got.err)
        assert.is_nil(got.data)
        assert_widened(got.envelope, case.golden)

        H.reset_ui()
        vim.cmd("Hali find")
        assert.equal(expected, H.wait_note(ERROR, 3000))
        H.settle(200)
        assert.is_false(H.picker_open())
      end)
    end

    it("still shows an unknown rule through its message and suggested_command", function()
      local body = widen(H.snap_json(UNKNOWN_CONCEPT))
      body.error.rule = "ZZ_FUTURE_RULE"
      H.serve({ stderr_text = vim.json.encode(body) .. "\n", exit = 1 })
      local err = run({ "find" }).err
      assert.matches(body.error.message, err, 1, true)
      assert.matches("Suggested command: " .. body.error.suggested_command, err, 1, true)
    end)

    it("still reads the rule: an uncataloged file gets the add command", function()
      H.edit(H.tmpdir() .. "/new.txt")
      H.serve({ stderr_text = widened(UNKNOWN_RESOURCE), exit = 1 })
      vim.cmd("Hali info")
      assert.matches("is not cataloged", H.wait_note(INFO, 3000), 1, true)
      assert.equal("", H.notes_text(ERROR))
    end)
  end)
end)
