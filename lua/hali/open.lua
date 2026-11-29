-- What a picker key does with a Resource. The only module that calls the OS opener.
local M = {}

--- Media types that start a program when opened: never handed to the OS opener (spec §5.3).
local LAUNCHABLE = {}
for _, media_type in ipairs({
  "application/x-desktop",
  "application/x-executable",
  "application/x-pie-executable",
  "application/x-sharedlib",
  "application/x-shellscript",
  "application/x-msdownload",
  "application/x-ms-dos-executable",
  "application/vnd.microsoft.portable-executable",
  "application/x-msi",
  "application/x-ms-shortcut",
  "application/vnd.appimage",
  "application/x-iso9660-appimage",
  "application/x-java-archive",
  "application/java-archive",
}) do
  LAUNCHABLE[media_type] = true
end

local EX = { edit = "edit", split = "split", vsplit = "vsplit", tab = "tabedit" }

local function warn(msg)
  vim.notify(msg, vim.log.levels.WARN)
end

local function system_open(record)
  if LAUNCHABLE[(record.media_type or ""):lower()] then
    warn(
      "hali: not opening "
        .. record.path
        .. " ("
        .. record.media_type
        .. ") with the system opener: it could start a program"
    )
    return
  end
  local _, err = vim.ui.open(record.path)
  if err then
    warn("hali: could not open " .. record.path .. ": " .. tostring(err))
  end
end

--- `how`: edit | split | vsplit | tab | system | yank.
function M.run(record, how)
  if how == "yank" then
    vim.fn.setreg(vim.v.register, record.path)
    vim.notify("hali: yanked " .. record.path, vim.log.levels.INFO)
    return
  end
  if record.missing then
    warn(
      "hali: "
        .. record.path
        .. " is missing. Run `hali relink` to find it again, or `hali relink <id> <new path>`."
    )
    return
  end
  if how == "system" or not record.editable then
    system_open(record)
    return
  end
  -- A structured, non-magic Ex command: `%`, `#`, `|`, backticks and spaces stay literal.
  local ok, err = pcall(vim.cmd, {
    cmd = EX[how],
    args = { record.path },
    magic = { file = false, bar = false },
  })
  if not ok then
    warn("hali: could not open " .. record.path .. ": " .. tostring(err))
  end
end

return M
