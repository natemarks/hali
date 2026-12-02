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
  "application/x-sh",
  "text/x-sh",
  "text/x-shellscript",
  "application/x-msdos-program",
  "application/x-ms-ne-executable",
  "application/x-java-jnlp-file",
  "application/vnd.flatpak",
  "application/vnd.flatpak.ref",
  "application/vnd.flatpak.repo",
  "application/vnd.debian.binary-package",
  "application/x-rpm",
  "application/vnd.snap",
  "application/x-mswinurl",
}) do
  LAUNCHABLE[media_type] = true
end

local EX = { edit = "edit", split = "split", vsplit = "vsplit", tab = "tabedit" }

local function warn(msg)
  vim.notify(msg, vim.log.levels.WARN)
end

--- The bare media type: parameters dropped, trimmed, lower-cased; "" when absent or not a string.
local function essence(media_type)
  if type(media_type) ~= "string" then
    return ""
  end
  -- Control characters (NUL included) are dropped, so none can hide a listed type.
  return vim.trim((media_type:gsub("%c", ""):gsub(";.*$", ""))):lower()
end

local function system_open(record)
  local media_type = essence(record.media_type)
  if LAUNCHABLE[media_type] then
    warn(
      "hali: not opening "
        .. record.path
        .. " ("
        .. media_type
        .. ") with the system opener: it could start a program"
    )
    return
  end
  -- Some xdg-open fallbacks decode the URI, then run `echo "$file"`, which reads backslash
  -- escapes: a different file than the one checked above. Refuse such a path.
  if record.path:find("[\\%c]") then
    warn(
      "hali: not opening "
        .. vim.inspect(record.path)
        .. " with the system opener: its path has a backslash or control character"
    )
    return
  end
  -- A file:// URI, so the opener has no `$VAR` or `~` to expand in the path.
  local _, err = vim.ui.open(vim.uri_from_fname(record.path))
  if err then
    warn("hali: could not open " .. record.path .. ": " .. tostring(err))
  end
end

--- `how`: edit | split | vsplit | tab | system | yank.
function M.run(record, how)
  -- Only an absolute path: anything else could be read as `+cmd`, `++opt`, a URL or a flag.
  if type(record.path) ~= "string" or record.path:sub(1, 1) ~= "/" then
    warn("hali: not opening " .. vim.inspect(record.path) .. ": not an absolute path")
    return
  end
  -- A NUL cannot be in a path: it would end it early, or make setreg throw.
  if record.path:find("\0", 1, true) then
    warn("hali: not opening " .. vim.inspect(record.path) .. ": its path holds a NUL byte")
    return
  end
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
