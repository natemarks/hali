-- Shared helpers for the plugin specs: the fake `hali`, notification capture, the recorded
-- `vim.ui.open` calls and the Telescope picker. No fixed sleeps: every wait is a `vim.wait`
-- on a condition.

local M = {}

M.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
M.fixture_dir = M.root .. "/spec/fixtures"
M.fake = M.fixture_dir .. "/hali"

--- The only argv the plugin may ever send the CLI, after the command, with the default limit.
M.FIND_LINE = "find\t--json\t--limit\t5000"

local FAKE_ENV = {
  "HALI_FAKE_STDOUT",
  "HALI_FAKE_STDERR",
  "HALI_FAKE_EXIT",
  "HALI_FAKE_SLEEP",
  "HALI_FAKE_LOG",
}
local original_path = vim.env.PATH
local original_home = vim.env.HOME
local original_notify = vim.notify
local original_cwd = vim.fn.getcwd()

M.notes = {}

-- ---- files and golden JSON ---------------------------------------------------------------------

function M.tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

function M.write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "wb"))
  file:write(text)
  file:close()
  return path
end

--- Path of a golden insta snapshot of the CLI, by name (`cli_find__find_tag_json`).
function M.snap(name)
  return M.root .. "/tests/snapshots/" .. name .. ".snap"
end

--- The decoded JSON of a golden snapshot (its front matter removed).
function M.snap_json(name)
  local body, dashes = {}, 0
  for _, line in ipairs(vim.fn.readfile(M.snap(name))) do
    if dashes >= 2 then
      table.insert(body, line)
    elseif line == "---" then
      dashes = dashes + 1
    end
  end
  return vim.json.decode(table.concat(body, "\n"))
end

--- The `results` of a golden `find --json` snapshot.
function M.records(name)
  return M.snap_json(name).results
end

function M.by_title(records, title)
  for _, record in ipairs(records) do
    if record.title == title then
      return record
    end
  end
  error("no record titled " .. title)
end

--- A find record with defaults, for the cases no golden snapshot covers.
function M.record(fields)
  return vim.tbl_extend("force", {
    id = "0192f0c4-0000-7000-8000-0000000000aa",
    path = "/TMP/files/example.txt",
    title = "example",
    media_type = "text/plain",
    editable = true,
    missing = false,
    stale = false,
    types = {},
    tags = {},
    byte_size = 6,
    modified = "2026-10-20T14:02:11Z",
  }, fields or {})
end

-- ---- the fake hali -----------------------------------------------------------------------------

--- Clear the notification capture, the recorded `vim.ui.open` calls and the editor state, but
--- keep the fake `hali` argv log: for specs that drive many pickers and read the log at the end.
function M.reset_ui()
  M.cleanup()
  M.notes = {}
  vim.notify = function(msg, level)
    table.insert(M.notes, { msg = tostring(msg), level = level or vim.log.levels.INFO })
  end
  for i = #_G.HaliSpec.ui_open, 1, -1 do
    table.remove(_G.HaliSpec.ui_open, i)
  end
  vim.v.errmsg = ""
  vim.fn.setreg(vim.v.register, "")
end

--- Reset everything a spec may have changed. Call it from `before_each`.
function M.reset()
  for _, name in ipairs(FAKE_ENV) do
    vim.env[name] = nil
  end
  vim.env.PATH = M.fixture_dir .. ":" .. original_path
  vim.env.HOME = original_home
  vim.api.nvim_set_current_dir(original_cwd)
  M.log_path = M.tmpdir() .. "/argv.log"
  vim.env.HALI_FAKE_LOG = M.log_path
  M.reset_ui()

  local hali = package.loaded["hali"]
  if hali then
    hali.setup({})
  end
  local cli = package.loaded["hali.cli"]
  if cli then
    cli.timeout_ms = 15000
  end
end

--- Close what a spec opened: pickers, splits, tabs, buffers. Call it from `after_each`.
function M.cleanup()
  pcall(vim.cmd, "stopinsert")
  pcall(vim.cmd, "silent! tabonly")
  pcall(vim.cmd, "silent! only")
  pcall(vim.cmd, "silent! %bwipeout!")
  vim.notify = original_notify
end

--- Forget every loaded `hali` module, so the next `require` starts from nothing.
function M.unload()
  for name in pairs(package.loaded) do
    if name == "hali" or name:match("^hali%.") then
      package.loaded[name] = nil
    end
  end
end

--- Choose what the fake `hali` prints. Fields: `stdout` / `stderr` (a golden snapshot name),
--- `stdout_text` / `stderr_text` (literal text), `exit`, `sleep`, `records` (a find envelope
--- built from these records).
function M.serve(opts)
  local dir = M.tmpdir()
  if opts.records then
    local envelope = {
      schema_version = 1,
      results = opts.records,
      total = #opts.records,
      truncated = false,
      next_offset = vim.NIL,
    }
    opts.stdout_text = vim.json.encode(envelope) .. "\n"
  end
  if opts.stdout then
    vim.env.HALI_FAKE_STDOUT = M.snap(opts.stdout)
  elseif opts.stdout_text then
    vim.env.HALI_FAKE_STDOUT = M.write(dir .. "/stdout", opts.stdout_text)
  end
  if opts.stderr then
    vim.env.HALI_FAKE_STDERR = M.snap(opts.stderr)
  elseif opts.stderr_text then
    vim.env.HALI_FAKE_STDERR = M.write(dir .. "/stderr", opts.stderr_text)
  end
  if opts.exit then
    vim.env.HALI_FAKE_EXIT = tostring(opts.exit)
  end
  if opts.sleep then
    vim.env.HALI_FAKE_SLEEP = tostring(opts.sleep)
  end
end

--- `require("hali").setup` pointing at the fake `hali` (extra options override).
function M.setup(extra)
  require("hali").setup(vim.tbl_extend("force", { cmd = M.fake, max_results = 5000 }, extra or {}))
end

--- A copy of the fake `hali` in a directory whose name has a space and shell metacharacters.
function M.spaced_fake(dirname)
  local dir = M.tmpdir() .. "/" .. dirname
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/hali"
  M.write(path, table.concat(vim.fn.readfile(M.fake), "\n") .. "\n")
  vim.uv.fs_chmod(path, tonumber("755", 8))
  return path
end

--- Every call the fake `hali` got, one string per call: the arguments, tab separated.
function M.argv_lines()
  if vim.uv.fs_stat(M.log_path) == nil then
    return {}
  end
  return vim.fn.readfile(M.log_path)
end

-- ---- notifications and vim.ui.open -------------------------------------------------------------

--- The text of every notification of a level, joined with newlines.
function M.notes_text(level)
  local texts = {}
  for _, note in ipairs(M.notes) do
    if note.level == level then
      table.insert(texts, note.msg)
    end
  end
  return table.concat(texts, "\n")
end

--- Wait until a notification of a level exists; return the text of that level.
function M.wait_note(level, timeout)
  local ok = vim.wait(timeout or 5000, function()
    return M.notes_text(level) ~= ""
  end, 20)
  assert(ok, "no notification of level " .. level .. "; got: " .. vim.inspect(M.notes))
  return M.notes_text(level)
end

--- Wait a little, to prove that something does NOT happen.
function M.settle(ms)
  vim.wait(ms or 200, function()
    return false
  end, 20)
end

--- The paths handed to `vim.ui.open` (a recording stub; nothing is ever launched).
function M.ui_open_calls()
  return _G.HaliSpec.ui_open
end

--- The global mappings of every mode, as sorted strings.
function M.keymaps()
  local found = {}
  for _, mode in ipairs({ "n", "i", "v", "x", "s", "o", "c", "t" }) do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      table.insert(
        found,
        table.concat({ mode, map.lhs, map.rhs or "", map.desc or "", tostring(map.callback) }, " ")
      )
    end
  end
  table.sort(found)
  return found
end

-- ---- the picker --------------------------------------------------------------------------------

--- The buffer of the open Telescope prompt, or nil.
function M.picker_buf()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "TelescopePrompt" then
      return buf
    end
  end
  return nil
end

function M.picker_open()
  return M.picker_buf() ~= nil
end

--- Wait for a picker with `count` results (any result when `count` is nil); return the picker.
function M.wait_for_picker(count, timeout)
  local state = require("telescope.actions.state")
  local picker
  local ok = vim.wait(timeout or 5000, function()
    local buf = M.picker_buf()
    if buf == nil then
      return false
    end
    picker = state.get_current_picker(buf)
    if picker == nil or picker.manager == nil then
      return false
    end
    local n = picker.manager:num_results()
    if count == nil then
      return n > 0
    end
    return n == count
  end, 20)
  assert(ok, "the picker did not open with " .. tostring(count) .. " results")
  return picker
end

--- The Resource records of the picker's entries, in order.
function M.picker_records(picker)
  local records = {}
  for i = 1, picker.manager:num_results() do
    table.insert(records, picker.manager:get_entry(i).value)
  end
  return records
end

--- The titles of the picker's entries, sorted (Telescope orders ties by its own rules).
function M.picker_titles(picker)
  local titles = {}
  for _, record in ipairs(M.picker_records(picker)) do
    table.insert(titles, record.title)
  end
  table.sort(titles)
  return titles
end

--- Put the cursor of the picker on the entry of a Resource id.
function M.select(picker, id)
  for i = 1, picker.manager:num_results() do
    if picker.manager:get_entry(i).value.id == id then
      picker:set_selection(picker:get_row(i))
      local selected = require("telescope.actions.state").get_selected_entry()
      assert(selected and selected.value.id == id, "could not select " .. id)
      return
    end
  end
  error("no picker entry for " .. id)
end

--- Press keys the way a user would, and run them to the end.
function M.press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

--- Every buffer whose name is exactly `path`.
function M.buffers_named(path)
  local found = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(buf) == path then
      table.insert(found, buf)
    end
  end
  return found
end

--- Open `:Hali find`, select a Resource and press a key on it.
function M.act(record, key, count)
  vim.cmd("Hali find")
  local picker = M.wait_for_picker(count)
  M.select(picker, record.id)
  M.press(key)
end

return M
