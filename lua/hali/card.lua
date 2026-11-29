-- The metadata card of a Resource (spec §10.3): plain lines and their highlights. No Telescope.
local text = require("hali.text")
local entry = require("hali.entry")

local M = {}

local sanitize = text.sanitize

local MAX_RELATIONS = 50
-- The title and tags lines are cut at this many characters, `…` included.
local LINE_CHARS = 120
-- With a `[missing]`/`[stale]` marker after it, the title also fits in this many columns, so the
-- marker stays within the first 140 even for wide characters.
local MARKED_TITLE_COLUMNS = 120
local RELATION_CHARS = 40
local MARKED_LINE_COLUMNS = 140
local MISSING_HINT =
  "Missing: the file is not at its recorded path. Run hali relink to find it, or hali relink <id> <new path>."
local STALE_HINT =
  "Stale: the file changed since hali recorded it. Run hali refresh <id> to record it again."

local function define_highlights()
  vim.api.nvim_set_hl(0, "HaliCardTitle", { link = "Title", default = true })
  vim.api.nvim_set_hl(0, "HaliCardLabel", { link = "Label", default = true })
  vim.api.nvim_set_hl(0, "HaliStale", { link = "WarningMsg", default = true })
  vim.api.nvim_set_hl(0, "HaliCardError", { link = "ErrorMsg", default = true })
  vim.api.nvim_set_hl(0, "HaliMissing", { link = "Comment", default = true })
end
define_highlights()
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("HaliCardHighlights", { clear = true }),
  callback = define_highlights,
})

local ns = vim.api.nvim_create_namespace("hali_card")

--- `s` (already sanitised, so Vim's string functions are safe on it) cut to `columns` display
--- columns, the last character `…` when it was cut.
local function fit_columns(s, columns)
  if vim.fn.strdisplaywidth(s) <= columns then
    return s
  end
  local n = vim.fn.strchars(s)
  local cut
  repeat
    n = n - 1
    cut = vim.fn.strcharpart(s, 0, n) .. "…"
  until n == 0 or vim.fn.strdisplaywidth(cut) <= columns
  return cut
end

--- `<n> B` below 1 KiB, else `%.1f <unit> (<n> B)`.
local function size(n)
  if type(n) ~= "number" then
    return "—"
  end
  if n < 1024 then
    return string.format("%d B", n)
  end
  local value, unit = n / 1024, "KiB"
  for _, next_unit in ipairs({ "MiB", "GiB" }) do
    if value < 1024 then
      break
    end
    value, unit = value / 1024, next_unit
  end
  return string.format("%.1f %s (%d B)", value, unit, n)
end

local function list(value)
  return type(value) == "table" and value or {}
end

local function types_text(types)
  local names = {}
  for _, name in ipairs(list(types)) do
    table.insert(names, sanitize(name))
  end
  return #names > 0 and table.concat(names, ", ") or "—"
end

local function tags_text(tags)
  local parts = {}
  for _, tag in ipairs(list(tags)) do
    local part = "#" .. sanitize(type(tag) == "table" and tag.id or nil)
    if type(tag) == "table" and type(tag.label) == "string" and tag.label ~= tag.id then
      part = part .. " (" .. sanitize(tag.label) .. ")"
    end
    table.insert(parts, part)
  end
  return #parts > 0 and table.concat(parts, ", ") or "—"
end

local function attributed(agent)
  if type(agent) ~= "table" then
    return "—"
  end
  if type(agent.name) == "string" then
    return sanitize(agent.name)
  end
  return sanitize(agent.id)
end

--- The card of `resource` (a show resource, or a find record while `show` is pending).
--- `opts`: `pending` (relations and catalog record still loading), `error` (why they are not
--- there; may hold newlines), `note` (a whole first line). Returns `lines, highlights`, each
--- highlight `{ line = <0-based>, col_start = <byte>, col_end = <byte, exclusive>, group }`.
function M.render(resource, opts)
  opts = opts or {}
  local lines, highlights = {}, {}

  local function hl(group, col_start, col_end)
    if col_end > col_start then
      table.insert(
        highlights,
        { line = #lines - 1, col_start = col_start, col_end = col_end, group = group }
      )
    end
  end
  local function add(line, group)
    table.insert(lines, line)
    if group then
      hl(group, 0, #line)
    end
  end
  local function field(label, value, indent)
    indent = indent or ""
    add(indent .. ("%-12s%s"):format(label, value))
    hl("HaliCardLabel", #indent, #indent + #label)
  end

  if opts.note ~= nil then
    add(sanitize(opts.note))
  end

  -- Cut after sanitising, so an escape cannot be split into a raw control character.
  local title = text.truncate(sanitize(resource.title), LINE_CHARS)
  local marker, marker_group, hint
  if resource.missing == true then
    marker, marker_group, hint = "[missing]", "HaliMissing", MISSING_HINT
  elseif resource.stale == true then
    marker, marker_group, hint = "[stale]", "HaliStale", STALE_HINT
  end
  if marker then
    title = fit_columns(title, MARKED_TITLE_COLUMNS)
    add(title .. "  " .. marker)
    hl("HaliCardTitle", 0, #title)
    hl(marker_group, #title + 2, #title + 2 + #marker)
    add(hint, marker_group)
  else
    add(title, "HaliCardTitle")
  end

  local media = sanitize(resource.media_type)
  if resource.editable ~= true then
    media = media .. "  ↗ opens with the system opener"
  end
  field("Types", types_text(resource.types))
  add(text.truncate(("%-12s%s"):format("Tags", tags_text(resource.tags)), LINE_CHARS))
  hl("HaliCardLabel", 0, #"Tags")
  field("Media type", media)
  field("Size", size(resource.byte_size))
  field("Modified", sanitize(resource.modified))
  field("Path", sanitize(resource.path))
  field("Id", sanitize(resource.id))

  add("")
  local deferred = (opts.error ~= nil and "unavailable") or (opts.pending and "loading…") or nil
  if deferred then
    field("Relations", deferred)
    if opts.error ~= nil then
      hl("HaliCardError", 12, #lines[#lines])
      for _, line in ipairs(vim.split(tostring(opts.error), "\n", { plain = true })) do
        add("  " .. sanitize(line), "HaliCardError")
      end
    end
    add("")
    add("Catalog record  " .. deferred)
    hl("HaliCardLabel", 0, #"Catalog record")
    if opts.error ~= nil then
      hl("HaliCardError", 16, #lines[#lines])
    end
    return lines, highlights
  end

  local relations = list(resource.relations)
  if #relations == 0 then
    field("Relations", "none")
  else
    add("Relations (" .. #relations .. ")")
    hl("HaliCardLabel", 0, #"Relations")
    for i, relation in ipairs(relations) do
      if i > MAX_RELATIONS then
        add("  … and " .. (#relations - MAX_RELATIONS) .. " more")
        break
      end
      relation = type(relation) == "table" and relation or {}
      local other = type(relation.resource) == "table" and relation.resource or {}
      local path = other.path
      if type(path) == "string" then
        path = entry.home_relative(path)
      end
      local head = "  "
        .. (relation.direction == "in" and "<-" or "->")
        .. " "
        .. text.truncate(sanitize(relation.relation), RELATION_CHARS)
        .. "  "
      local title = text.truncate(sanitize(other.title), LINE_CHARS)
      local tail = "  " .. text.truncate(sanitize(path), LINE_CHARS)
      if other.missing == true then
        -- The marker stays within the first 140 columns: the title is cut to fit, and the marker
        -- comes before a path that would push it past.
        title = fit_columns(
          title,
          math.max(MARKED_LINE_COLUMNS - #"  [missing]" - vim.fn.strdisplaywidth(head), 1)
        )
        local before = head .. title
        if vim.fn.strdisplaywidth(before .. tail) + #"  [missing]" <= MARKED_LINE_COLUMNS then
          before = before .. tail
          tail = ""
        end
        add(before .. "  [missing]" .. tail)
        hl("HaliMissing", #before + 2, #before + 2 + #"[missing]")
      else
        add(head .. title .. tail)
      end
    end
  end

  add("")
  local record = resource.catalog_record
  if type(record) ~= "table" then
    add("Catalog record  —")
    hl("HaliCardLabel", 0, #"Catalog record")
    return lines, highlights
  end
  add("Catalog record", "HaliCardLabel")
  field("Id", sanitize(record.id), "  ")
  field("Issued", sanitize(record.issued), "  ")
  field("Modified", sanitize(record.modified), "  ")
  field("Attributed", attributed(record.attributed_to), "  ")
  return lines, highlights
end

--- Replace the lines of `bufnr` and its card highlights with these.
function M.apply(bufnr, lines, highlights)
  local modifiable = vim.bo[bufnr].modifiable
  vim.bo[bufnr].modifiable = true
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  for _, h in ipairs(highlights) do
    vim.api.nvim_buf_set_extmark(bufnr, ns, h.line, h.col_start, {
      end_col = h.col_end,
      hl_group = h.group,
    })
  end
  vim.bo[bufnr].modifiable = modifiable
end

return M
