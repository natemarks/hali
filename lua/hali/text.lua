-- Text from the CLI made safe to show (spec §9.3), and paths quoted for a shell command line.
local M = {}

--- Whether a code point is one spec §9.3 escapes: a control (C0, DEL, C1), a line or paragraph
--- separator, a bidi control or an invisible format character. ZWNJ and ZWJ are kept.
local function escaped(cp)
  return cp < 0x20
    or (cp >= 0x7f and cp <= 0x9f)
    or cp == 0xad
    or cp == 0x61c
    or cp == 0x180e
    or cp == 0x200b
    or cp == 0x200e
    or cp == 0x200f
    or cp == 0x2028
    or cp == 0x2029
    or (cp >= 0x202a and cp <= 0x202e)
    or (cp >= 0x2060 and cp <= 0x2064)
    or (cp >= 0x2066 and cp <= 0x206f)
    or cp == 0xfeff
    or (cp >= 0xfff9 and cp <= 0xfffb)
    or (cp >= 0xe0000 and cp <= 0xe007f)
end

--- `s` with each spec §9.3 character written `\u{<hex>}`; anything that is not a string is `—`.
--- Bytes that are not UTF-8 are kept as they are (Neovim shows them as `<xx>`).
function M.sanitize(s)
  if type(s) ~= "string" then
    return "—"
  end
  -- Every escaped character starts with a byte below 0x20, 0x7f, or a lead byte of 0xc2 and up.
  if not s:find("[%z\1-\31\127\194-\244]") then
    return s
  end
  local out = {}
  local i, n = 1, #s
  while i <= n do
    local b = s:byte(i)
    local len, cp
    if b < 0x80 then
      len, cp = 1, b
    elseif b >= 0xc2 and b < 0xe0 then
      len, cp = 2, b - 0xc0
    elseif b >= 0xe0 and b < 0xf0 then
      len, cp = 3, b - 0xe0
    elseif b >= 0xf0 and b < 0xf5 then
      len, cp = 4, b - 0xf0
    end
    local valid = len ~= nil and i + len - 1 <= n
    if valid then
      for j = i + 1, i + len - 1 do
        local c = s:byte(j)
        if c < 0x80 or c > 0xbf then
          valid = false
          break
        end
        cp = cp * 64 + (c - 0x80)
      end
    end
    if not valid then
      table.insert(out, s:sub(i, i))
      i = i + 1
    else
      if escaped(cp) then
        table.insert(out, string.format("\\u{%x}", cp))
      else
        table.insert(out, s:sub(i, i + len - 1))
      end
      i = i + len
    end
  end
  return table.concat(out)
end

--- The byte length of the character that starts at byte `i` of `s`: a valid UTF-8 sequence, else
--- one byte (so a stray continuation byte counts as a character of its own).
local function char_len(s, i)
  local b = s:byte(i)
  local len = (b >= 0xc2 and b < 0xe0 and 2)
    or (b >= 0xe0 and b < 0xf0 and 3)
    or (b >= 0xf0 and b < 0xf5 and 4)
    or 1
  for j = i + 1, i + len - 1 do
    local c = s:byte(j)
    if c == nil or c < 0x80 or c > 0xbf then
      return 1
    end
  end
  return len
end

--- At most `n` characters of `s`, the last one `…` when it was cut; never inside a UTF-8
--- character. Every byte that does not continue a valid sequence counts as a character, so no
--- character is over 4 bytes and the result is under 4 * n + 3 bytes. Counted in Lua, so a NUL
--- or a byte that is not UTF-8 cannot make it throw.
function M.truncate(s, n)
  local i, count, cut_at = 1, 0, nil
  while i <= #s do
    count = count + 1
    if count == n then
      cut_at = i
    elseif count > n then
      return s:sub(1, (cut_at or 1) - 1) .. "…"
    end
    i = i + char_len(s, i)
  end
  return s
end

--- `s` sanitised and cut at `n` characters (`M.truncate`), fast however long `s` is: the raw
--- string is cut first, a character past `n` so the cut still shows, and only that head is
--- sanitised. Escaping never shortens a character, so this equals cutting the whole sanitised
--- string. Anything that is not a string is `—`.
function M.sanitize_cut(s, n)
  if type(s) ~= "string" then
    return M.sanitize(s)
  end
  return M.truncate(M.sanitize(M.truncate(s, n + 1)), n)
end

--- At most `cap` bytes of `s`, cut before a UTF-8 continuation byte.
function M.cap_bytes(s, cap)
  if #s <= cap then
    return s
  end
  local cut = cap
  while cut > 0 and bit.band(s:byte(cut + 1), 0xC0) == 0x80 do
    cut = cut - 1
  end
  return s:sub(1, cut)
end

--- Whether `s` can be copied into any shell command: no backslash, and none of `!` (history
--- expansion in csh) or U+2018 to U+201B (single quotes in PowerShell).
function M.shell_safe(s)
  return not s:find("[\\!]")
    and not s:find("\u{2018}", 1, true)
    and not s:find("\u{2019}", 1, true)
    and not s:find("\u{201a}", 1, true)
    and not s:find("\u{201b}", 1, true)
end

--- `s` as one POSIX shell word: bare when it is plain and cannot be read as an option, else
--- single-quoted (`'` as `'\''`).
function M.shell_quote(s)
  if s:match("^[A-Za-z0-9._/][A-Za-z0-9._/-]*$") then
    return s
  end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

return M
