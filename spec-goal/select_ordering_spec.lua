-- #32 review findings: the fallback menus work with a select UI that calls `on_choice` while its
-- float is still open (mini.pick's `ui_select`: `nvim_win_call(target, on_choice)`, then the float
-- is closed, and the close fires WinEnter/BufEnter). Whatever a menu does on a choice, it does after
-- the select UI is closed: a tick later (`vim.schedule`). Also: the actions menu opens a tick after
-- a Resource is chosen, and hostile strings and paths reach the same guards as with Telescope.
local H = require("spec.helpers")

local TAGS = "cli_find__find_tag_json"
local TAGS_DESCRIBE = "cli_find__describe_tags_json"
local TYPES_DESCRIBE = "cli_type__describe_types_json"
local TYPE_FIND = "cli_type__find_type_json"
local RELATIONS = "cli_relation__show_relations_json"
local WARN, ERROR = vim.log.levels.WARN, vim.log.levels.ERROR

local function offline(fn)
  H.without_telescope(fn)
end

describe("the vim.ui.select fallback with a float-based select UI", function()
  local sel
  local real_run
  local ran

  --- How many floating windows are open.
  local function floats()
    local count = 0
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        count = count + 1
      end
    end
    return count
  end

  --- Record, for each `vim.ui.select` call, the window it was called from and the floats open.
  local function watch_select()
    local plain = vim.ui.select
    vim.ui.select = function(items, opts, on_choice)
      local open = floats()
      plain(items, opts, on_choice)
      local call = sel.calls[#sel.calls]
      call.target = vim.api.nvim_get_current_win()
      call.floats_open = open
    end
  end

  --- Answer a menu as mini.pick does: its float is open and focused, `on_choice` is called inside
  --- the window the menu was started from, and the float is closed afterwards.
  local function choose_like_mini(call, index)
    local buf = vim.api.nvim_create_buf(false, true)
    local float = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      row = 1,
      col = 1,
      width = 20,
      height = 3,
    })
    ran = ran or {}
    ran.float = float
    vim.api.nvim_win_call(call.target, function()
      call.on_choice(call.items[index], index)
    end)
    if vim.api.nvim_win_is_valid(float) then
      vim.api.nvim_win_close(float, true)
    end
  end

  before_each(function()
    H.reset()
    H.setup()
    vim.env.HOME = "/TMP"
    package.loaded["nvim-web-devicons"] = nil
    sel = H.capture_select()
    watch_select()
    ran = nil
    local open = require("hali.open")
    real_run = open.run
    open.run = function(...)
      ran = ran or {}
      ran.calls = (ran.calls or 0) + 1
      ran.float_open = ran.float ~= nil and vim.api.nvim_win_is_valid(ran.float)
      ran.win = vim.api.nvim_get_current_win()
      return real_run(...)
    end
  end)
  after_each(function()
    require("hali.open").run = real_run
    H.cleanup()
  end)

  local function file_record()
    local path = H.tmpdir() .. "/note.txt"
    H.write(path, "hello\n")
    return H.record({ title = "note", path = path })
  end

  it("opens the Resources menu of a Concept chosen in a float", function()
    H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
    H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS })
    offline(function()
      vim.cmd("Hali concepts")
      local call = sel.wait(1)
      assert.equal(0, call.floats_open)
      choose_like_mini(call, 3)
      local resources = sel.wait(2)
      assert.equal("Hali: Concept mammal", resources.opts.prompt)
      assert.equal(0, resources.floats_open, "the menu opened while a float was still open")
      assert.equal("", H.notes_text(ERROR))
    end)
  end)

  it("opens the Resources menu of a Type chosen in a float", function()
    H.route({ sub = "describe", stdout = TYPES_DESCRIBE })
    H.route({ sub = "find", ref = "--type=Document", stdout = TYPE_FIND })
    offline(function()
      vim.cmd("Hali types")
      local call = sel.wait(1)
      choose_like_mini(call, 1)
      local resources = sel.wait(2)
      assert.equal("Hali: Type Document", resources.opts.prompt)
      assert.equal(0, resources.floats_open, "the menu opened while a float was still open")
    end)
  end)

  it("opens the actions menu of a Resource chosen in a float", function()
    H.route({ sub = "describe", stdout = TAGS_DESCRIBE })
    H.route({ sub = "find", ref = "--tag=mammal", stdout = TAGS })
    offline(function()
      vim.cmd("Hali concepts")
      choose_like_mini(sel.wait(1), 3)
      choose_like_mini(sel.wait(2), 1)
      local menu = sel.wait(3)
      assert.equal("hali.action", menu.opts.kind)
      assert.equal("Hali: mammal doc", menu.opts.prompt)
      assert.equal(0, menu.floats_open, "the actions menu opened while a float was still open")
    end)
  end)

  it("runs the chosen action after the select UI is closed, where it started", function()
    local record = file_record()
    H.serve({ records = { record } })
    offline(function()
      vim.cmd("Hali find")
      local start = vim.api.nvim_get_current_win()
      choose_like_mini(sel.wait(1), 1)
      local menu = sel.wait(2)
      assert.equal(0, menu.floats_open)
      ran = nil
      choose_like_mini(menu, 1)
      assert.is_true(vim.wait(3000, function()
        return ran ~= nil and ran.calls ~= nil
      end, 10))
      assert.equal(1, ran.calls)
      assert.is_false(ran.float_open, "the action ran while the select float was still open")
      assert.equal(start, ran.win)
      assert.equal(record.path, vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(start)))
    end)
  end)
end)

describe("the fallback menus follow the choice by a tick", function()
  local sel

  before_each(function()
    H.reset()
    H.setup()
    vim.env.HOME = "/TMP"
    package.loaded["nvim-web-devicons"] = nil
    sel = H.capture_select()
  end)
  after_each(function()
    package.loaded["nvim-web-devicons"] = nil
    H.cleanup()
  end)

  it("opens the actions menu a tick after a Resource is chosen, not inside on_choice", function()
    H.serve({ records = { H.record({ title = "note", path = "/TMP/files/note.txt" }) } })
    offline(function()
      vim.cmd("Hali find")
      local call = sel.wait(1)
      sel.choose(call, 1)
      assert.equal(1, #sel.calls)
      assert.equal("Hali: note", sel.wait(2).opts.prompt)
    end)
  end)

  it("runs an action a tick after it is chosen, not inside on_choice", function()
    local path = H.tmpdir() .. "/note.txt"
    H.write(path, "hello\n")
    H.serve({ records = { H.record({ title = "note", path = path }) } })
    offline(function()
      vim.cmd("Hali find")
      sel.choose(sel.wait(1), 1)
      local menu = sel.wait(2)
      sel.choose(menu, 1)
      assert.same({}, H.buffers_named(path))
      assert.is_true(vim.wait(3000, function()
        return #H.buffers_named(path) == 1
      end, 10))
    end)
  end)
end)

describe("hostile data through the fallback", function()
  local sel

  before_each(function()
    H.reset()
    H.setup()
    vim.env.HOME = "/TMP"
    package.loaded["nvim-web-devicons"] = nil
    sel = H.capture_select()
  end)
  after_each(function()
    package.loaded["nvim-web-devicons"] = nil
    H.cleanup()
  end)

  it("shows a relation id with a newline escaped, never raw", function()
    local path = H.edit(H.tmpdir() .. "/r1.txt")
    local base = H.snap_json(RELATIONS).resource
    base.relations[1].relation = "x\ny\27z"
    H.route({ sub = "show", ref = path, resource = base })
    offline(function()
      vim.cmd("Hali related")
      local line = sel.lines(sel.wait(1))[1]
      assert.equal("-> x\\u{a}y\\u{1b}z  r2  —  /fixtures/relations/r2.txt  [missing]", line)
      assert.is_nil(line:find("%c"))
    end)
  end)

  it("refuses a path with a NUL byte through the actions menu, and opens nothing", function()
    H.serve({ records = { H.record({ title = "nul", path = "/TMP/a\0b" }) } })
    offline(function()
      vim.cmd("Hali find")
      sel.choose(sel.wait(1), 1)
      sel.pick(sel.wait(2), 1)
      assert.matches("NUL", H.wait_note(WARN, 3000), 1, true)
      assert.same({}, H.ui_open_calls())
    end)
  end)

  it("refuses a relative path through the actions menu, and opens nothing", function()
    H.serve({ records = { H.record({ title = "rel", path = "rel/x.txt" }) } })
    offline(function()
      vim.cmd("Hali find")
      sel.choose(sel.wait(1), 1)
      sel.pick(sel.wait(2), 1)
      assert.matches("not an absolute path", H.wait_note(WARN, 3000), 1, true)
      assert.same({}, H.ui_open_calls())
    end)
  end)
end)
