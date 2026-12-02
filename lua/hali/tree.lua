-- The tree of Concepts (by `broader`) or Types (by `parents`) from `hali describe`, as rows and
-- lines (spec §10.1). Pure: no Telescope, no process.
local text = require("hali.text")

local M = {}

--- The tree stops at this many rows, however many paths a diamond-heavy hierarchy has.
M.MAX_ROWS = 10000

--- The walk also stops after this many child visits (a child already on the path costs a visit
--- but no row), so a hub-and-chain graph cannot freeze the editor.
local MAX_STEPS = 10 * M.MAX_ROWS

--- The shown indent stops growing at this many levels; a row's `depth` stays exact.
local MAX_INDENT = 20

local CHARS = 120

--- The ordinal (what the fuzzy filter matches) is at most this many bytes.
local ORDINAL_BYTES = 2000

--- The rows of the tree over `nodes` (describe's list) whose parent ids are under `key`: a list
--- of `{ node = <node>, depth = <0 for a root> }`, and whether it was cut at `M.MAX_ROWS` rows or
--- at ten times that many child visits.
--- A root has no parent in the list. A node appears under each of its parents (once, however
--- often it lists that parent) with its whole subtree; a node already on the path is not
--- descended into; nodes no root reaches are walked afterwards as roots, in the list's order.
--- Siblings keep the list's order. The walk keeps its own stack, so a deep chain cannot
--- overflow the Lua stack.
function M.rows(nodes, key)
  local by_id = {}
  for _, node in ipairs(nodes) do
    by_id[node.id] = node
  end
  local children, roots = {}, {}
  for _, node in ipairs(nodes) do
    local has_parent, seen = false, {}
    for _, parent in ipairs(node[key] or {}) do
      if by_id[parent] ~= nil and not seen[parent] then
        seen[parent] = true
        has_parent = true
        children[parent] = children[parent] or {}
        table.insert(children[parent], node)
      end
    end
    if not has_parent then
      table.insert(roots, node)
    end
  end

  local rows, reached, on_path = {}, {}, {}
  local truncated, steps = false, 0

  -- Walk the tree under `start` depth first; false once the cap is hit, so the walk stops there.
  local function walk(start)
    -- Each frame: the node, its depth and how many of its children were visited.
    local stack = {}
    local function enter(node, depth)
      if #rows == M.MAX_ROWS then
        truncated = true
        return false
      end
      table.insert(rows, { node = node, depth = depth })
      reached[node.id] = true
      on_path[node.id] = true
      table.insert(stack, { node = node, depth = depth, next = 1 })
      return true
    end
    if not enter(start, 0) then
      return false
    end
    while #stack > 0 do
      local frame = stack[#stack]
      local child = (children[frame.node.id] or {})[frame.next]
      if child == nil then
        on_path[frame.node.id] = nil
        stack[#stack] = nil
      else
        frame.next = frame.next + 1
        steps = steps + 1
        local over = steps > MAX_STEPS
        if over then
          truncated = true
        end
        if over or (not on_path[child.id] and not enter(child, frame.depth + 1)) then
          for _, open in ipairs(stack) do
            on_path[open.node.id] = nil
          end
          return false
        end
      end
    end
    return true
  end

  for _, root in ipairs(roots) do
    if not walk(root) then
      return rows, truncated
    end
  end
  for _, node in ipairs(nodes) do
    if not reached[node.id] and not walk(node) then
      return rows, truncated
    end
  end
  return rows, truncated
end

-- The shown and matched strings of each node, made once: a node appears in many rows of a
-- diamond-heavy tree, and its strings may be huge.
local made = setmetatable({}, { __mode = "k" })

local function strings_of(node)
  local strings = made[node]
  if strings == nil then
    strings = {
      label = text.sanitize_cut(node.label, CHARS),
      id = text.sanitize_cut(node.id, CHARS),
    }
    made[node] = strings
  end
  return strings
end

--- What the fuzzy filter matches for `node`: its label, id and alt labels, each sanitised, as
--- far as they fit in `ORDINAL_BYTES` (label first, then id, then alt labels in order).
function M.ordinal(node)
  local strings = strings_of(node)
  if strings.ordinal == nil then
    local parts, size = {}, 0
    local function add(value)
      -- No more raw bytes than the room left: escaping only lengthens, so this is enough.
      local raw = type(value) == "string" and text.cap_bytes(value, ORDINAL_BYTES - size) or value
      local part = text.cap_bytes(text.sanitize(raw), ORDINAL_BYTES - size)
      table.insert(parts, part)
      size = size + #part + 1
    end
    add(node.label)
    if size < ORDINAL_BYTES then
      add(node.id)
    end
    local alts = type(node.alt_labels) == "table" and node.alt_labels or {}
    for _, alt in ipairs(alts) do
      if size >= ORDINAL_BYTES then
        break
      end
      add(alt)
    end
    strings.ordinal = text.cap_bytes(table.concat(parts, " "), ORDINAL_BYTES)
  end
  return strings.ordinal
end

--- The text of a row and its highlights (`{ { first_byte, end_byte }, group }`, end exclusive):
--- two spaces per level (at most 20 levels), the label, and `  #<id>` (`kind` "concept") or `  (<id>)` (`kind`
--- "type") when the id differs from the label. Label and id are sanitised (spec §9.3) and each
--- cut at 120 characters.
function M.line(row, kind)
  local node = row.node
  local strings = strings_of(node)
  local line = ("  "):rep(math.min(row.depth, MAX_INDENT)) .. strings.label
  local highlights = {}
  if node.id ~= node.label then
    local suffix, group
    if kind == "type" then
      suffix, group = "(" .. strings.id .. ")", "Comment"
    else
      suffix, group = "#" .. strings.id, "Special"
    end
    line = line .. "  "
    local first = #line
    line = line .. suffix
    table.insert(highlights, { { first, #line }, group })
  end
  return line, highlights
end

return M
