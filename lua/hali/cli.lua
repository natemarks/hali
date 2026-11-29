-- The only module that starts a process, and only ever `hali describe --json`, `hali find --json`
-- (with at most one `--tag=<Concept id>` or `--type=<Type id>`) or `hali show --json`.
local config = require("hali.config")
local text = require("hali.text")

local M = {}

--- The one `schema_version` of the JSON output this plugin reads (spec §8).
M.SCHEMA_VERSION = 1

--- The allow-list: for each subcommand the plugin may run, the argv after the command. A builder
--- gets the caller's args and returns that argv, or nil and why the args are refused.
local BUILD = {
  describe = function(args)
    if #args ~= 1 or vim.tbl_count(args) ~= 1 then
      return nil, "hali: describe takes no arguments here"
    end
    return { "describe", "--json" }
  end,
  find = function(args)
    local argv = { "find", "--json", "--limit", string.format("%d", config.get().max_results) }
    if #args == 1 and vim.tbl_count(args) == 1 then
      return argv
    end
    local flag = args.tag ~= nil and "tag" or "type"
    local id = args[flag]
    if #args ~= 1 or vim.tbl_count(args) ~= 2 or type(id) ~= "string" or id == "" then
      return nil, "hali: find takes nothing here, or one Concept or Type id: a non-empty string"
    end
    -- A NUL would cut the C argument short, so the CLI would see another id.
    if id:find("\0", 1, true) then
      return nil, "hali: a " .. flag .. " id holds a NUL character: " .. text.sanitize(id)
    end
    -- One `--tag=<id>` token: an id that starts with `-` is never read as an option.
    table.insert(argv, "--" .. flag .. "=" .. id)
    return argv
  end,
  show = function(args)
    local ref = args[2]
    if #args ~= 2 or vim.tbl_count(args) ~= 2 or type(ref) ~= "string" or ref == "" then
      return nil, "hali: show takes exactly one ref, a non-empty string"
    end
    -- After `--`, a ref that starts with `-` is never read as an option.
    return { "show", "--json", "--", ref }
  end,
}

--- Whether `value` is a list (a table with the keys 1..n only) whose every item passes `item`.
local function list_of(value, item)
  if type(value) ~= "table" then
    return false
  end
  local count = 0
  for _, v in pairs(value) do
    count = count + 1
    if not item(v) then
      return false
    end
  end
  return count == #value
end

local function is_string(v)
  return type(v) == "string"
end

--- A Concept or Type as `describe` lists it: a string id and a list of string parent ids under
--- `key`. Its other fields are read with care where they are shown.
local function node_of(key)
  return function(node)
    return type(node) == "table" and type(node.id) == "string" and list_of(node[key], is_string)
  end
end

--- An item of `show`'s `relations[]`: its other Resource has a string path and title.
local function relation(item)
  return type(item) == "table"
    and type(item.resource) == "table"
    and type(item.resource.path) == "string"
    and type(item.resource.title) == "string"
end

--- A record of `find`'s `results[]`: string id, path and title.
local function record(item)
  return type(item) == "table"
    and type(item.id) == "string"
    and type(item.path) == "string"
    and type(item.title) == "string"
end

--- Whether `v` is a non-negative integer.
local function count(v)
  return type(v) == "number" and v >= 0 and v == math.floor(v) and v < math.huge
end

--- Whether decoded stdout is a result of the subcommand. Unknown keys are ignored; the lists the
--- pickers walk are checked item by item, so a malformed answer is an error, never a Lua error.
local VALID = {
  describe = function(data)
    return list_of(data.concepts, node_of("broader"))
      and list_of(data.types, node_of("parents"))
      and type(data.relation_kinds) == "table"
  end,
  find = function(data)
    return list_of(data.results, record)
      and (data.truncated == nil or type(data.truncated) == "boolean")
      and (data.total == nil or count(data.total))
  end,
  show = function(data)
    return type(data.resource) == "table"
      and (data.resource.relations == nil or list_of(data.resource.relations, relation))
  end,
}

-- Raw stderr is capped in bytes, envelope fields in characters; never inside a UTF-8 character.
local STDERR_CAP = 500
local FIELD_CAP = 500

--- Fixed 15 s; a field only so the specs can shorten it.
M.timeout_ms = 15000

local function decode(s)
  local ok, value = pcall(vim.json.decode, s)
  if ok and type(value) == "table" then
    return value
  end
  return nil
end

--- Each line of `s` sanitised (spec §9.3), the line breaks kept.
local function sanitize_lines(s)
  local lines = vim.split(s, "\n", { plain = true })
  for i, line in ipairs(lines) do
    lines[i] = text.sanitize(line)
  end
  return table.concat(lines, "\n")
end

--- The text of an error envelope: message, fix, then the suggested command (shown, never run).
--- Each field is sanitised, so the text is safe for a notification or a buffer.
local function envelope_text(envelope)
  -- Sanitised first, then capped in Lua: a NUL would make Vim's string functions throw.
  local function field(value)
    return text.truncate(text.sanitize(tostring(value)), FIELD_CAP)
  end
  local lines = { "hali: " .. field(envelope.error.message) }
  if type(envelope.error.suggested_fix) == "string" then
    table.insert(lines, field(envelope.error.suggested_fix))
  end
  if type(envelope.error.suggested_command) == "string" then
    table.insert(lines, "Suggested command: " .. field(envelope.error.suggested_command))
  end
  return table.concat(lines, "\n")
end

--- (err, data, envelope) for a finished process of subcommand `sub`; a fourth value,
--- `{ schema_version = <n> }`, only when an exit-0 answer speaks another schema_version.
local function handle(sub, result)
  if result.code == 124 and result.signal ~= 0 then
    return "hali: " .. sub .. " timed out after " .. (M.timeout_ms / 1000) .. " s", nil, nil
  end
  if result.code ~= 0 then
    local envelope = decode(result.stderr or "")
    if envelope and type(envelope.error) == "table" and envelope.error.message then
      return envelope_text(envelope), nil, envelope
    end
    local stderr = vim.trim(text.cap_bytes(vim.trim(result.stderr or ""), STDERR_CAP))
    local message = "hali: " .. sub .. " failed (exit " .. result.code .. ")"
    if stderr ~= "" then
      message = message .. ": " .. sanitize_lines(stderr)
    end
    return message, nil, nil
  end
  local not_result = "hali: " .. sub .. " printed output that is not a " .. sub .. " result"
  local data = decode(result.stdout or "")
  if data == nil then
    return not_result, nil, nil
  end
  -- The version comes before the shape: a newer or older CLI may print another shape.
  local version = data.schema_version
  if
    type(version) ~= "number"
    or version ~= math.floor(version)
    or version < 0
    or version >= 2 ^ 31
  then
    return not_result, nil, nil
  end
  if version ~= M.SCHEMA_VERSION then
    return string.format(
      "hali: the hali CLI speaks schema_version %d and this plugin reads %d: %s",
      version,
      M.SCHEMA_VERSION,
      version > M.SCHEMA_VERSION and "upgrade the plugin" or "upgrade the hali CLI"
    ),
      nil,
      nil,
      { schema_version = version }
  end
  if not VALID[sub](data) then
    return not_result, nil, nil
  end
  return nil, data, nil
end

--- Run a read-only hali subcommand asynchronously: `{ "describe" }`, `{ "find" }`,
--- `{ "find", tag = <Concept id> }`, `{ "find", type = <Type id> }` or `{ "show", <ref> }`.
--- `on_done(err, data, envelope)` always runs on the main loop: `err` is a message for the user
--- (or nil), `data` the decoded JSON, `envelope` the decoded error envelope when there was one.
--- When an exit-0 answer speaks another schema_version, a fourth argument says so:
--- `{ schema_version = <n> }`.
--- Returns the `vim.system` handle, or nil when nothing was started.
function M.run(args, on_done)
  local function refuse(message)
    vim.schedule(function()
      on_done(message, nil, nil)
    end)
  end
  local sub = type(args) == "table" and args[1] or nil
  local build = type(sub) == "string" and BUILD[sub] or nil
  if build == nil then
    refuse(
      "hali: the plugin only runs describe, find and show, not `"
        .. text.sanitize(tostring(sub))
        .. "`"
    )
    return nil
  end
  local tail, why = build(args)
  if tail == nil then
    refuse(why)
    return nil
  end
  local settings = config.get()
  local argv = {}
  if type(settings.cmd) == "table" then
    vim.list_extend(argv, settings.cmd)
  else
    table.insert(argv, settings.cmd)
  end
  vim.list_extend(argv, tail)

  local ok, started = pcall(
    vim.system,
    argv,
    { text = true, timeout = M.timeout_ms },
    function(result)
      vim.schedule(function()
        on_done(handle(sub, result))
      end)
    end
  )
  if not ok then
    refuse(
      "hali: cannot run `" .. text.sanitize(argv[1]) .. "`: " .. text.sanitize(tostring(started))
    )
    return nil
  end
  return started
end

return M
