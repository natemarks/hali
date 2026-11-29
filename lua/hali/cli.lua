-- The only module that starts a process, and only ever `hali find --json`.
local config = require("hali.config")

local M = {}

-- The sole subcommands the plugin may run. Anything else is refused without spawning.
local READ_ONLY = { find = true }
-- Raw stderr is capped in bytes, envelope fields in characters; never inside a UTF-8 character.
local STDERR_CAP = 500
local FIELD_CAP = 500

--- Fixed 15 s; a field only so the specs can shorten it.
M.timeout_ms = 15000

local function decode(text)
  local ok, value = pcall(vim.json.decode, text)
  if ok and type(value) == "table" then
    return value
  end
  return nil
end

--- At most `cap` bytes of `text`, cut before a UTF-8 continuation byte.
local function cap_bytes(text, cap)
  if #text <= cap then
    return text
  end
  local cut = cap
  while cut > 0 and bit.band(text:byte(cut + 1), 0xC0) == 0x80 do
    cut = cut - 1
  end
  return text:sub(1, cut)
end

--- At most `FIELD_CAP` characters of `text`, the last one `…` when it was cut.
local function cap_field(text)
  text = tostring(text)
  if vim.fn.strchars(text) <= FIELD_CAP then
    return text
  end
  return vim.fn.strcharpart(text, 0, FIELD_CAP - 1) .. "…"
end

--- The text of an error envelope: message, fix, then the suggested command (shown, never run).
local function envelope_text(envelope)
  local lines = { "hali: " .. cap_field(envelope.error.message) }
  if type(envelope.error.suggested_fix) == "string" then
    table.insert(lines, cap_field(envelope.error.suggested_fix))
  end
  if type(envelope.error.suggested_command) == "string" then
    table.insert(lines, "Suggested command: " .. cap_field(envelope.error.suggested_command))
  end
  return table.concat(lines, "\n")
end

--- (err, data) for a finished process.
local function handle(result)
  if result.code == 124 and result.signal ~= 0 then
    return "hali: find timed out after " .. (M.timeout_ms / 1000) .. " s", nil
  end
  if result.code ~= 0 then
    local envelope = decode(result.stderr or "")
    if envelope and type(envelope.error) == "table" and envelope.error.message then
      return envelope_text(envelope), nil
    end
    local stderr = vim.trim(cap_bytes(vim.trim(result.stderr or ""), STDERR_CAP))
    local text = "hali: find failed (exit " .. result.code .. ")"
    if stderr ~= "" then
      text = text .. ": " .. stderr
    end
    return text, nil
  end
  local data = decode(result.stdout or "")
  if data == nil or type(data.results) ~= "table" then
    return "hali: find printed output that is not a find result", nil
  end
  return nil, data
end

--- Run a read-only hali subcommand asynchronously; `on_done(err, data)` runs on the main loop.
--- `err` is a message for the user (or nil), `data` the decoded JSON.
function M.run(args, on_done)
  local sub = args[1]
  if type(sub) ~= "string" or not READ_ONLY[sub] then
    vim.schedule(function()
      on_done("hali: the plugin only runs find, not `" .. tostring(sub) .. "`", nil)
    end)
    return
  end
  local settings = config.get()
  local argv = {}
  if type(settings.cmd) == "table" then
    vim.list_extend(argv, settings.cmd)
  else
    table.insert(argv, settings.cmd)
  end
  vim.list_extend(argv, { "find", "--json", "--limit", string.format("%d", settings.max_results) })

  local ok, err = pcall(vim.system, argv, { text = true, timeout = M.timeout_ms }, function(result)
    vim.schedule(function()
      on_done(handle(result))
    end)
  end)
  if not ok then
    vim.schedule(function()
      on_done("hali: cannot run `" .. argv[1] .. "`: " .. tostring(err), nil)
    end)
  end
end

return M
