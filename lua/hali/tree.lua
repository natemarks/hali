-- The tree of Concepts (by `broader`) or Types (by `parents`) from `hali describe`, as rows and
-- lines (spec §10.1). Pure: no Telescope, no process.
local text = require("hali.text")

local M = {}

--- The tree stops at this many rows, however many paths a diamond-heavy hierarchy has.
M.MAX_ROWS = 10000

local CHARS = 120

--- The rows of the tree over `nodes` (describe's list) whose parent ids are under `key`: a list
--- of `{ node = <node>, depth = <0 for a root> }`, and whether it was cut at `M.MAX_ROWS`.
--- A root has no parent in the list. A node appears under each of its parents with its whole
--- subtree; a node already on the path is not descended into; nodes no root reaches are walked
--- afterwards as roots, in the list's order. Siblings keep the list's order.
function M.rows(nodes, key)
  local by_id = {}
  for _, node in ipairs(nodes) do
    by_id[node.id] = node
  end
  local children, roots = {}, {}
  for _, node in ipairs(nodes) do
    local has_parent = false
    for _, parent in ipairs(node[key] or {}) do
      if by_id[parent] ~= nil then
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
  local truncated = false
  -- Returns false once the cap is hit, so the walk stops there.
  local function walk(node, depth)
    if #rows == M.MAX_ROWS then
      truncated = true
      return false
    end
    table.insert(rows, { node = node, depth = depth })
    reached[node.id] = true
    on_path[node.id] = true
    for _, child in ipairs(children[node.id] or {}) do
      if not on_path[child.id] and not walk(child, depth + 1) then
        on_path[node.id] = nil
        return false
      end
    end
    on_path[node.id] = nil
    return true
  end

  for _, root in ipairs(roots) do
    if not walk(root, 0) then
      return rows, truncated
    end
  end
  for _, node in ipairs(nodes) do
    if not reached[node.id] and not walk(node, 0) then
      return rows, truncated
    end
  end
  return rows, truncated
end

--- The text of a row and its highlights (`{ { first_byte, end_byte }, group }`, end exclusive):
--- two spaces per level, the label, and `  #<id>` (`kind` "concept") or `  (<id>)` (`kind`
--- "type") when the id differs from the label. Label and id are sanitised (spec §9.3) and each
--- cut at 120 characters.
function M.line(row, kind)
  local node = row.node
  local line = ("  "):rep(row.depth) .. text.truncate(text.sanitize(node.label), CHARS)
  local highlights = {}
  if node.id ~= node.label then
    local id = text.truncate(text.sanitize(node.id), CHARS)
    local suffix, group
    if kind == "type" then
      suffix, group = "(" .. id .. ")", "Comment"
    else
      suffix, group = "#" .. id, "Special"
    end
    line = line .. "  "
    local first = #line
    line = line .. suffix
    table.insert(highlights, { { first, #line }, group })
  end
  return line, highlights
end

return M
