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
  "HALI_FAKE_DONE",
  "HALI_FAKE_ROUTES",
}
local original_path = vim.env.PATH
local original_home = vim.env.HOME
local original_notify = vim.notify
local original_select = vim.ui.select
local original_cwd = vim.fn.getcwd()
local original_columns = vim.o.columns
local original_lines = vim.o.lines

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
  M.routes_path = nil
  M.log_path = M.tmpdir() .. "/argv.log"
  vim.env.HALI_FAKE_LOG = M.log_path
  M.done_path = M.tmpdir() .. "/done.log"
  vim.env.HALI_FAKE_DONE = M.done_path
  M.reset_ui()
  -- After the pickers are closed: Telescope would redraw an open picker at the new size.
  vim.o.columns = original_columns
  vim.o.lines = original_lines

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
  -- Close a picker the way a user does, so Telescope tears its windows (and a preview) down
  -- before the screen size changes back.
  local prompt = M.picker_buf()
  if prompt then
    pcall(require("telescope.actions").close, prompt)
  end
  pcall(vim.cmd, "stopinsert")
  pcall(vim.cmd, "silent! tabonly")
  pcall(vim.cmd, "silent! only")
  pcall(vim.cmd, "silent! %bwipeout!")
  vim.notify = original_notify
  vim.ui.select = original_select
  M.restore_has()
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

--- The last arguments of the fake `hali` calls whose sleep ran to its end (a killed call leaves
--- nothing here).
function M.done_lines()
  if vim.uv.fs_stat(M.done_path) == nil then
    return {}
  end
  return vim.fn.readfile(M.done_path)
end

--- Wait until `ref` is in the fake's argv log as the last argument of a `show` call.
function M.wait_shown(ref, timeout)
  local ok = vim.wait(timeout or 3000, function()
    for _, line in ipairs(M.argv_lines()) do
      if line == M.show_line(ref) then
        return true
      end
    end
    return false
  end, 20)
  assert(ok, "show " .. ref .. " was never called: " .. vim.inspect(M.argv_lines()))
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
    -- An error was shown: no picker is coming, so stop waiting (and say what was shown).
    if M.notes_text(vim.log.levels.ERROR) ~= "" then
      return true
    end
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
  local errors = M.notes_text(vim.log.levels.ERROR)
  assert(errors == "", "an error was shown instead of the picker: " .. errors)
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

-- ---- the vocabulary pickers, `describe` and related (#31) ---------------------------------------

--- The argv line the fake logs for `find` with the default limit and one more token:
--- `H.find_line("--tag=mammal")`.
function M.find_line(flag)
  return M.FIND_LINE .. "\t" .. flag
end

--- The stdout of a `describe --json` answer (JSON text, for `stdout_text`) with the given
--- Concepts and Types; its relation kinds are those of the empty golden.
function M.describe(concepts, types)
  local base = M.snap_json("cli_describe__describe_json_empty")
  return vim.json.encode({
    schema_version = 1,
    core_version = base.core_version,
    store = base.store,
    counts = {
      resources = 0,
      concepts = #(concepts or {}),
      types = #(types or {}),
      relation_kinds = #base.relation_kinds,
      relations = 0,
    },
    concepts = concepts or {},
    types = types or {},
    relation_kinds = base.relation_kinds,
  }) .. "\n"
end

--- A Concept as `describe` lists it.
function M.concept(id, label, broader, alt_labels)
  return { id = id, label = label or id, alt_labels = alt_labels or {}, broader = broader or {} }
end

--- A Type as `describe` lists it.
function M.type_node(id, label, parents)
  return { id = id, label = label or id, parents = parents or {} }
end

--- The text of every entry of a picker, in the order Telescope shows them.
function M.displays(picker)
  local texts = {}
  for i = 1, picker.manager:num_results() do
    local entry = picker.manager:get_entry(i)
    table.insert(texts, (entry:display()))
  end
  return texts
end

--- Put the cursor of the picker on the first entry whose text is `text`; return its index.
function M.select_row(picker, text)
  for i = 1, picker.manager:num_results() do
    if (picker.manager:get_entry(i):display()) == text then
      picker:set_selection(picker:get_row(i))
      local selected = require("telescope.actions.state").get_selected_entry()
      assert(selected and (selected:display()) == text, "could not select " .. text)
      return i
    end
  end
  error("no picker entry shown as " .. vim.inspect(text) .. ": " .. vim.inspect(M.displays(picker)))
end

--- Forget every route, so the next `route` starts a new list.
function M.clear_routes()
  M.routes_path = nil
  vim.env.HALI_FAKE_ROUTES = nil
end

--- Edit a real file in the current window; return its path as Neovim names it.
function M.edit(path, text)
  M.write(path, text or "hello\n")
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_buf_get_name(0)
end

-- ---- show routes, the wide screen, previews and the info float (#30) ---------------------------

--- The argv line the fake logs for `cli.run({ "show", ref })`.
function M.show_line(ref)
  return "show\t--json\t--\t" .. ref
end

--- A `show` resource built from a find record: no relations and a catalog record, both
--- overridable through `fields`.
function M.show_resource(record, fields)
  return vim.tbl_extend("force", record, {
    relations = {},
    catalog_record = {
      id = "0192f0c4-0000-7000-8000-0000000000cc",
      issued = "2026-10-24T09:30:00Z",
      modified = "2026-10-24T09:30:00Z",
      attributed_to = { id = "0192f0c4-0000-7000-8000-0000000000dd", name = "Tester" },
    },
  }, fields or {})
end

--- Route one call of the fake `hali` by subcommand and last argument. The first route that
--- matches wins, so give a specific `ref` before a `*` one. Fields: `sub` (default "show"),
--- `ref` (default "*"), the answer as for `serve` (`stdout`, `stderr`, `stdout_text`,
--- `stderr_text`) or `resource` (a show envelope around that Resource), `exit`, `sleep`.
--- A call no route matches gets the `serve` answer.
function M.route(opts)
  local dir = M.tmpdir()
  if opts.resource then
    opts.stdout_text = vim.json.encode({ schema_version = 1, resource = opts.resource }) .. "\n"
  end
  local out, err = "-", "-"
  if opts.stdout then
    out = M.snap(opts.stdout)
  elseif opts.stdout_text then
    out = M.write(dir .. "/stdout", opts.stdout_text)
  end
  if opts.stderr then
    err = M.snap(opts.stderr)
  elseif opts.stderr_text then
    err = M.write(dir .. "/stderr", opts.stderr_text)
  end
  if M.routes_path == nil then
    M.routes_path = M.tmpdir() .. "/routes"
    vim.env.HALI_FAKE_ROUTES = M.routes_path
  end
  local file = assert(io.open(M.routes_path, "ab"))
  file:write(table.concat({
    opts.sub or "show",
    opts.ref or "*",
    out,
    err,
    tostring(opts.exit or 0),
    tostring(opts.sleep or "-"),
  }, "\t") .. "\n")
  file:close()
end

--- Widen the screen to 200x50, where Telescope shows a preview. `reset` restores 80x24.
function M.wide()
  vim.o.columns = 200
  vim.o.lines = 50
end

--- The buffer of the picker's preview, or nil.
function M.preview_buf(picker)
  local previewer = picker.previewer
  local bufnr = previewer and previewer.state and previewer.state.bufnr
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    return bufnr
  end
  return nil
end

--- The lines of the picker's preview buffer (none when it has no preview buffer yet).
function M.preview_lines(picker)
  local bufnr = M.preview_buf(picker)
  if bufnr == nil then
    return {}
  end
  return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
end

--- Wait until the picker's preview buffer holds `pattern` (plain text); return its lines.
--- Options: `timeout` (ms, default 3000) and `never` (plain text that must not appear in the
--- preview at any poll: the spec fails when it does).
function M.wait_preview(picker, pattern, opts)
  opts = opts or {}
  assert(picker.previewer, "the picker has no previewer")
  local lines, forbidden
  local ok = vim.wait(opts.timeout or 3000, function()
    lines = M.preview_lines(picker)
    local text = table.concat(lines, "\n")
    if opts.never and text:find(opts.never, 1, true) then
      forbidden = text
      return true
    end
    return text:find(pattern, 1, true) ~= nil
  end, 20)
  if forbidden ~= nil then
    error("the preview showed " .. opts.never .. ":\n" .. forbidden)
  end
  assert(ok, "the preview never held " .. pattern .. "; it holds:\n" .. table.concat(lines, "\n"))
  return lines
end

--- Every highlight group applied in a buffer (by extmark or highlight call), as a set.
function M.buffer_groups(bufnr)
  local groups = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, -1, 0, -1, { details = true })) do
    local group = mark[4].hl_group
    if group then
      groups[group] = true
    end
  end
  return groups
end

--- The floating windows that are not Telescope's (what `:Hali info` opens).
function M.hali_floats()
  local floats = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      local buf = vim.api.nvim_win_get_buf(win)
      if not vim.bo[buf].filetype:match("^Telescope") and vim.bo[buf].buftype ~= "prompt" then
        table.insert(floats, win)
      end
    end
  end
  return floats
end

--- The one `:Hali info` float as `win, buf`, or nil when there is none. Fails on two.
function M.hali_float()
  local floats = M.hali_floats()
  assert(#floats <= 1, "more than one float is open: " .. #floats)
  if #floats == 0 then
    return nil
  end
  return floats[1], vim.api.nvim_win_get_buf(floats[1])
end

--- Wait for the `:Hali info` float; return `win, buf`.
function M.wait_float(timeout)
  -- A warning or an error means no float is coming: stop waiting, and say what was shown.
  local ok = vim.wait(timeout or 3000, function()
    return #M.hali_floats() > 0
      or M.notes_text(vim.log.levels.ERROR) ~= ""
      or M.notes_text(vim.log.levels.WARN) ~= ""
  end, 20)
  ok = ok and #M.hali_floats() > 0
  assert(ok, "no float opened; notifications: " .. vim.inspect(M.notes))
  return M.hali_float()
end

--- Run `fn` with Telescope unavailable: `require("telescope")` and `require("telescope.*")` fail
--- while it runs, and what was loaded is put back after. An error in `fn` is raised again.
function M.without_telescope(fn)
  local searchers = package.loaders
  local blocker = function(name)
    if name == "telescope" or name:match("^telescope%.") then
      error("telescope is blocked by the spec")
    end
    return nil
  end
  local saved = {}
  for name in pairs(package.loaded) do
    if name == "telescope" or name:match("^telescope%.") then
      saved[name] = package.loaded[name]
      package.loaded[name] = nil
    end
  end
  table.insert(searchers, 1, blocker)
  local ok, err = pcall(fn)
  table.remove(searchers, 1)
  for name, module in pairs(saved) do
    package.loaded[name] = module
  end
  if not ok then
    error(err, 0)
  end
end

--- Record every way the plugin could start a process (`vim.system` also shows as `uv.spawn`,
--- which is what it calls). `watch.spawned()` is the list of command lines started since;
--- `watch.restore()` puts every function back.
function M.watch_spawns()
  local calls, saved = {}, {}
  local function wrap(tbl, name, label)
    local original = tbl[name]
    table.insert(saved, { tbl, name, rawget(tbl, name) })
    tbl[name] = function(...)
      table.insert(calls, { label = label, args = { ... } })
      return original(...)
    end
  end
  wrap(vim.fn, "system", "vim.fn.system")
  wrap(vim.fn, "systemlist", "vim.fn.systemlist")
  wrap(vim.fn, "jobstart", "vim.fn.jobstart")
  wrap(io, "popen", "io.popen")
  wrap(os, "execute", "os.execute")
  wrap(vim.uv, "spawn", "uv.spawn")
  local watch = {}
  function watch.spawned()
    local lines = {}
    for _, call in ipairs(calls) do
      if call.label == "uv.spawn" then
        local options = type(call.args[2]) == "table" and call.args[2] or {}
        table.insert(lines, call.args[1] .. " " .. table.concat(options.args or {}, " "))
      else
        table.insert(lines, call.label .. " " .. vim.inspect(call.args))
      end
    end
    return lines
  end
  function watch.restore()
    for i = #saved, 1, -1 do
      saved[i][1][saved[i][2]] = saved[i][3]
    end
  end
  return watch
end

-- ---- the vim.ui.select fallback, an old Neovim and :checkhealth (#32) --------------------------

--- Replace `vim.ui.select` with a recorder (`cleanup` and `reset` put the real one back). It
--- returns `capture`: `capture.calls` (each `{ items, opts, on_choice }`, in order),
--- `capture.wait(n)` (the n-th call, once it exists), `capture.lines(call)` (what each item shows:
--- `opts.format_item(item)`), `capture.choose(call, index)` and `capture.cancel(call)` (answer the
--- way `vim.ui.select` does, on the main loop), `capture.restore()`.
function M.capture_select()
  local capture = { calls = {} }
  vim.ui.select = function(items, opts, on_choice)
    table.insert(capture.calls, { items = items, opts = opts or {}, on_choice = on_choice })
  end
  function capture.wait(n, timeout)
    local ok = vim.wait(timeout or 5000, function()
      -- An error was shown: no menu is coming, so stop waiting (and say what was shown).
      return #capture.calls >= n or M.notes_text(vim.log.levels.ERROR) ~= ""
    end, 20)
    local errors = M.notes_text(vim.log.levels.ERROR)
    assert(#capture.calls >= n or errors == "", "an error was shown instead of a menu: " .. errors)
    assert(ok and #capture.calls >= n, "vim.ui.select was not called " .. n .. " time(s)")
    return capture.calls[n]
  end
  function capture.lines(call)
    local format = call.opts.format_item or tostring
    local lines = {}
    for _, item in ipairs(call.items) do
      table.insert(lines, (format(item)))
    end
    return lines
  end
  function capture.choose(call, index)
    assert(call.items[index] ~= nil, "no menu item " .. index)
    call.on_choice(call.items[index], index)
  end
  --- `choose`, then let one tick pass: a menu runs what was chosen after the select UI is closed
  --- (`vim.schedule`), so its effect is there only after this.
  function capture.pick(call, index)
    capture.choose(call, index)
    vim.wait(50, function()
      return false
    end, 10)
  end
  function capture.cancel(call)
    call.on_choice(nil, nil)
  end
  function capture.restore()
    vim.ui.select = original_select
  end
  return capture
end

local saved_has

--- Make `vim.fn.has(feature)` answer 0 for one feature (`has("nvim-0.12")` says an older Neovim);
--- `cleanup` and `reset` put it back.
function M.stub_has(feature)
  if saved_has == nil then
    saved_has = { rawget(vim.fn, "has") }
  end
  local real = vim.fn.has
  vim.fn.has = function(name, ...)
    if name == feature then
      return 0
    end
    return real(name, ...)
  end
end

function M.restore_has()
  if saved_has ~= nil then
    vim.fn.has = saved_has[1]
    saved_has = nil
  end
end

--- Run `:checkhealth hali` and return the lines of its buffer. The buffer stays current until
--- `cleanup` wipes it.
function M.checkhealth()
  vim.cmd("checkhealth hali")
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

--- The first line of a `:checkhealth` buffer that holds `needle` (plain) at a level: "OK",
--- "WARNING" or "ERROR" (`- <icon> <LEVEL> <text>`), or "INFO" (a list item with no level
--- marker, `- <text>`). Nil when there is none.
function M.health_line(lines, level, needle)
  for _, line in ipairs(lines) do
    if line:find(needle, 1, true) and line:match("^%- ") then
      local marked = false
      for _, name in ipairs({ "OK", "WARNING", "ERROR" }) do
        if line:match("^%-%s+%S+%s+" .. name .. "%s") then
          marked = name
        end
      end
      if (level == "INFO" and not marked) or level == marked then
        return line
      end
    end
  end
  return nil
end

return M
