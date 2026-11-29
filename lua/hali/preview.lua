-- The find picker's preview (spec §10.3): an editable Resource's contents through a bounded read
-- of its own, else the metadata card from `hali show`. Telescope's own file previewer is never
-- used: it runs a shell command built from the file name and opens FIFOs.
local card = require("hali.card")

local M = {}

local CAP = 256 * 1024
local TRUNCATED = "… preview stops at 256 KiB"

local uv = vim.uv

--- Read at most `CAP` bytes of the regular file at the absolute, literal `path`, without
--- following a symlink or opening a FIFO or device. `done(content, truncated)` on success, else
--- `done(nil, nil, reason)`; always on the main loop.
local function read(path, done)
  local function finish(...)
    local args = { n = select("#", ...), ... }
    vim.schedule(function()
      done(unpack(args, 1, args.n))
    end)
  end
  if type(path) ~= "string" or path:sub(1, 1) ~= "/" then
    return finish(nil, nil, "not an absolute path")
  end
  uv.fs_lstat(path, function(lerr, lstat)
    if lerr then
      return finish(nil, nil, "cannot be read: " .. tostring(lerr))
    end
    if lstat.type == "link" then
      return finish(nil, nil, "a symbolic link")
    end
    if lstat.type ~= "file" then
      return finish(nil, nil, "not a regular file")
    end
    -- Non-blocking, so a FIFO swapped in after the lstat cannot hang the open.
    local flags = bit.bor(uv.constants.O_RDONLY, uv.constants.O_NONBLOCK)
    uv.fs_open(path, flags, 0, function(oerr, fd)
      if oerr then
        return finish(nil, nil, "cannot be read: " .. tostring(oerr))
      end
      local function fail(reason)
        uv.fs_close(fd, function() end)
        finish(nil, nil, reason)
      end
      uv.fs_fstat(fd, function(ferr, fstat)
        if ferr then
          return fail("cannot be read: " .. tostring(ferr))
        end
        if fstat.type ~= "file" then
          return fail("not a regular file")
        end
        if fstat.dev ~= lstat.dev or fstat.ino ~= lstat.ino then
          return fail("cannot be read: the file was replaced while it was opened")
        end
        local chunks, got = {}, 0
        local function step()
          uv.fs_read(fd, CAP - got, got, function(rerr, data)
            if rerr then
              return fail("cannot be read: " .. tostring(rerr))
            end
            if data and #data > 0 then
              table.insert(chunks, data)
              got = got + #data
              if got < CAP then
                return step()
              end
            end
            uv.fs_close(fd, function() end)
            finish(table.concat(chunks), got >= CAP and fstat.size > CAP)
          end)
        end
        step()
      end)
    end)
  end)
end

--- The filetype for a path, when it is a plain name.
local function filetype(path)
  local ft = vim.filetype.match({ filename = path })
  if type(ft) == "string" and ft:match("^[%w_.-]+$") then
    return ft
  end
  return nil
end

--- A Telescope previewer for find records. Each picker gets its own: the `show` cache and the
--- in-flight call belong to the picker session.
function M.new()
  local previewers = require("telescope.previewers")
  local putils = require("telescope.previewers.utils")
  local cli = require("hali.cli")

  local cache = {} -- id -> show resource
  local inflight -- { id, handle }: the one `show` running
  local view -- { bufnr, record, note }: what the preview shows now

  local function drawable(self, v)
    return v ~= nil
      and v == view
      and self.state ~= nil
      and self.state.bufnr == v.bufnr
      and vim.api.nvim_buf_is_valid(v.bufnr)
  end

  local function draw_card(self, v, resource, opts)
    if drawable(self, v) then
      opts.note = v.note
      card.apply(v.bufnr, card.render(resource, opts))
    end
  end

  local function draw_content(self, v, content, truncated)
    if not drawable(self, v) then
      return
    end
    local lines = vim.split(content, "\n", { plain = true })
    if lines[#lines] == "" then
      table.remove(lines)
    end
    if truncated then
      table.insert(lines, TRUNCATED)
    end
    vim.api.nvim_buf_set_lines(v.bufnr, 0, -1, false, lines)
    local ft = filetype(v.record.path)
    if ft then
      -- No FileType autocmds: no ftplugin or language server attaches to a preview.
      vim.api.nvim_buf_call(v.bufnr, function()
        vim.cmd({ cmd = "setlocal", args = { "filetype=" .. ft }, mods = { noautocmd = true } })
      end)
      putils.highlighter(v.bufnr, ft)
    end
  end

  --- Kill the `show` in flight; its answer is then never drawn or cached.
  local function cancel()
    if inflight then
      local handle = inflight.handle
      inflight = nil
      if handle then
        pcall(handle.kill, handle, "sigterm")
      end
    end
  end

  local function show_card(self, v)
    local id = v.record.id
    if cache[id] then
      return draw_card(self, v, cache[id], {})
    end
    draw_card(self, v, v.record, { pending = true })
    if inflight and inflight.id == id then
      return
    end
    cancel()
    local request = { id = id }
    inflight = request
    request.handle = cli.run({ "show", id }, function(err, data)
      if inflight ~= request then
        return
      end
      inflight = nil
      if err == nil then
        cache[id] = data.resource
      end
      if view == nil or view.record.id ~= id then
        return
      end
      if err then
        draw_card(self, view, view.record, { pending = true, error = err })
      else
        draw_card(self, view, data.resource, {})
      end
    end)
  end

  return previewers.new_buffer_previewer({
    title = "Hali",
    define_preview = function(self, entry)
      local record = entry.value
      if inflight and inflight.id ~= record.id then
        cancel()
      end
      local v = { bufnr = self.state.bufnr, record = record }
      view = v
      if record.editable == true and record.missing ~= true then
        read(record.path, function(content, truncated, reason)
          if v ~= view then
            return
          end
          if content and not content:find("\0", 1, true) then
            return draw_content(self, v, content, truncated)
          end
          v.note = "Not previewed: " .. (reason or "binary content")
          show_card(self, v)
        end)
      else
        -- A Missing Resource's file is never read, even when something is at its path.
        show_card(self, v)
      end
    end,
    teardown = function()
      cancel()
      view = nil
      cache = {}
    end,
  })
end

return M
