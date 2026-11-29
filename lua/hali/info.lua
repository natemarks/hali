-- `:Hali info`: the current buffer's Resource as a read-only floating card (spec §10.3).
-- No Telescope. It only ever runs `hali show`; for a file that is not cataloged it shows the
-- `hali add` command and never runs it.
local card = require("hali.card")
local text = require("hali.text")

local M = {}

local TITLE_CHARS = 60

-- The open float, replaced by the next one.
local current_win

local function close(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

local function open_float(resource)
  local lines, highlights = card.render(resource)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  card.apply(buf, lines, highlights)
  vim.bo[buf].modifiable = false

  local longest = 0
  for _, line in ipairs(lines) do
    longest = math.max(longest, vim.fn.strdisplaywidth(line))
  end
  local width = math.min(math.max(longest + 2, 40), math.min(100, vim.o.columns - 4))
  width = math.max(width, 1)
  local height = math.max(math.min(#lines, vim.o.lines - 4), 1)
  local config = {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(math.floor((vim.o.lines - height - 2) / 2), 0),
    col = math.max(math.floor((vim.o.columns - width - 2) / 2), 0),
    style = "minimal",
    border = "rounded",
  }
  local title = text.truncate(text.sanitize(resource.title), TITLE_CHARS)
  if title ~= "" then
    config.title = title
    config.title_pos = "center"
  end

  close(current_win)
  local win = vim.api.nvim_open_win(buf, true, config)
  current_win = win
  -- Long lines are cut, never wrapped: one row per card line.
  vim.wo[win].wrap = false
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, function()
      close(win)
    end, { buffer = buf, nowait = true, desc = "hali: close the card" })
  end
  vim.api.nvim_create_autocmd("WinLeave", {
    buffer = buf,
    once = true,
    callback = function()
      -- A window cannot be closed while it is being left.
      vim.schedule(function()
        close(win)
      end)
    end,
  })
end

--- The notification for a file that is not cataloged: the `hali add` command to copy (shown,
--- never run), or why there is none. Shared with `:Hali related`.
function M.not_cataloged(path)
  local safe = text.sanitize(path)
  -- A control or invisible character, or one that another shell reads inside single quotes (a
  -- backslash, `!`, a typographic quote): no command to copy, since it might not name this path.
  if safe ~= path or not text.shell_safe(path) then
    vim.notify(
      "hali: "
        .. safe
        .. " is not cataloged. Its path holds a character that is not safe to copy into a"
        .. " shell command: quote it by hand to catalog it.",
      vim.log.levels.INFO
    )
    return
  end
  vim.notify(
    "hali: "
      .. path
      .. " is not cataloged. Catalog it with (POSIX shell):\nhali add "
      .. text.shell_quote(path),
    vim.log.levels.INFO
  )
end

--- The absolute path of the file that buffer `bufnr` holds, symlinks not resolved (so `show` is
--- asked even when the file is gone), or nil for a buffer that holds no file: a special buftype,
--- no name, or a `scheme://` name.
function M.buffer_path(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if vim.bo[bufnr].buftype ~= "" or name == "" or name:match("^%a[%w+.-]*://") then
    return nil
  end
  return vim.fn.fnamemodify(name, ":p")
end

--- Show the card of the current buffer's file.
function M.show()
  local buf = vim.api.nvim_get_current_buf()
  local path = M.buffer_path(buf)
  if path == nil then
    vim.notify("hali: :Hali info needs a buffer that holds a file", vim.log.levels.WARN)
    return
  end
  require("hali.cli").run({ "show", path }, function(err, data, envelope)
    if err then
      if envelope and envelope.error.rule == "UNKNOWN_RESOURCE" then
        M.not_cataloged(path)
      else
        vim.notify(err, vim.log.levels.ERROR)
      end
      return
    end
    -- Only over the buffer it was asked from: never steal the focus from where the user went.
    if vim.api.nvim_get_current_buf() == buf then
      open_float(data.resource)
    end
  end)
end

return M
