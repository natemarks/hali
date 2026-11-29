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

--- At most `n` characters of `s`, the last one `…` when it was cut; never inside a UTF-8
--- character. Counted in Lua, so a NUL or a byte that is not UTF-8 cannot make it throw.
function M.truncate(s, n)
  -- The byte where each character starts: any byte that is not a continuation byte.
  local starts = 0
  for i = 1, #s do
    local b = s:byte(i)
    if b < 0x80 or b > 0xbf then
      starts = starts + 1
      if starts == n then
        -- Character n starts here; cut before it when more characters follow.
        local rest = s:sub(i)
        local more = rest:find("[^\128-\191]", 2)
        if more == nil then
          return s
        end
        return s:sub(1, i - 1) .. "…"
      end
    end
  end
  return s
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
