-- How a Resource shows in a picker: one line and its highlights.
local M = {}

local function define_highlights()
  vim.api.nvim_set_hl(0, "HaliMissing", { link = "Comment", default = true })
end
define_highlights()
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("HaliEntryHighlights", { clear = true }),
  callback = define_highlights,
})

--- `/home/me/x` as `~/x`; a path outside the home directory is returned as it is.
function M.home_relative(path)
  local home = vim.env.HOME
  if home == nil or home == "" then
    return path
  end
  home = home:gsub("/+$", "")
  if home == "" then
    return path
  end
  if path == home then
    return "~"
  end
  if vim.startswith(path, home .. "/") then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

--- The devicon and its highlight group, or nil when nvim-web-devicons is not installed.
local function devicon(record)
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if not ok or type(devicons) ~= "table" or type(devicons.get_icon) ~= "function" then
    return nil
  end
  local name = vim.fs.basename(record.path)
  local found, icon, group = pcall(devicons.get_icon, name, vim.fn.fnamemodify(name, ":e"), {
    default = true,
  })
  if not found or type(icon) ~= "string" or icon == "" then
    return nil
  end
  return icon, group
end

--- The line for a Resource and its highlights: a list of `{ { first_byte, end_byte }, group }`
--- (Telescope's convention, end exclusive).
function M.parts(record)
  local text, highlights = "", {}
  local function add(piece, group)
    if text ~= "" then
      text = text .. "  "
    end
    local first = #text
    text = text .. piece
    if group then
      table.insert(highlights, { { first, #text }, group })
    end
  end

  local icon, icon_group = devicon(record)
  if icon then
    add(icon, icon_group)
  end
  add(record.title)
  local types = record.types or {}
  add(#types > 0 and table.concat(types, ", ") or "—", "Type")
  for _, tag in ipairs(record.tags or {}) do
    add("#" .. tag.id, "Special")
  end
  add(M.home_relative(record.path), "Directory")
  if record.missing then
    add("[missing]")
    -- A Missing Resource is dimmed as a whole.
    highlights = { { { 0, #text }, "HaliMissing" } }
  elseif not record.editable then
    add("↗", "Comment")
  end
  return text, highlights
end

--- The plain line of a Resource for the `vim.ui.select` fallback: the pieces of `M.parts` with
--- no devicon, each escaped (spec §9.3), the title cut at 120 characters.
function M.plain(record)
  local text = require("hali.text")
  local pieces = { text.sanitize_cut(record.title, 120) }
  local types = {}
  for _, t in ipairs(type(record.types) == "table" and record.types or {}) do
    table.insert(types, text.sanitize(t))
  end
  table.insert(pieces, #types > 0 and table.concat(types, ", ") or "—")
  for _, tag in ipairs(type(record.tags) == "table" and record.tags or {}) do
    table.insert(pieces, "#" .. text.sanitize(type(tag) == "table" and tag.id or nil))
  end
  table.insert(pieces, text.sanitize(M.home_relative(record.path)))
  if record.missing then
    table.insert(pieces, "[missing]")
  elseif not record.editable then
    table.insert(pieces, "↗")
  end
  return table.concat(pieces, "  ")
end

--- The plain line of one item of `show`'s `relations[]`: `-> <relation id>  ` (out) or
--- `<- <relation id>  ` (in), then the plain line of the other Resource.
function M.plain_related(rel)
  local text = require("hali.text")
  local relation = text.sanitize_cut(rel.relation, 120)
  return (rel.direction == "out" and "-> " or "<- ") .. relation .. "  " .. M.plain(rel.resource)
end

--- A Telescope entry. The value is the record, unchanged.
function M.make(record)
  local ordinal = { record.title }
  for _, tag in ipairs(record.tags or {}) do
    table.insert(ordinal, tag.id)
    table.insert(ordinal, tag.label)
  end
  table.insert(ordinal, M.home_relative(record.path))
  return {
    value = record,
    ordinal = table.concat(ordinal, " "),
    display = function(_)
      return M.parts(record)
    end,
  }
end

--- A Telescope entry for one item of `show`'s `relations[]`: the line starts `-> <relation id>  `
--- (out) or `<- <relation id>  ` (in), then the Resource's line. The value is the nested record.
function M.related(rel)
  local text = require("hali.text")
  local record = rel.resource
  local relation = text.truncate(text.sanitize(rel.relation), 120)
  local prefix = (rel.direction == "out" and "-> " or "<- ") .. relation .. "  "
  local item = M.make(record)
  return {
    value = record,
    ordinal = relation .. " " .. item.ordinal,
    display = function(_)
      local line, highlights = M.parts(record)
      local shifted = {}
      for _, highlight in ipairs(highlights) do
        table.insert(shifted, {
          { highlight[1][1] + #prefix, highlight[1][2] + #prefix },
          highlight[2],
        })
      end
      return prefix .. line, shifted
    end,
  }
end

return M
