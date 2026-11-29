#!/usr/bin/env bash
# Goal map 5b: `make lua-test` runs plenary-busted headless with temporary XDG dirs, exits 0 on
# passing specs (and when spec/ has none) and non-zero on a failing spec; plenary and telescope
# are pinned by 40-hex revision; .deps/ is ignored by git.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

PLENARY=74b06c6c75e4eeb3108ec01852001636d85a932b
TELESCOPE=7d324792b7943e4aa16ad007212e6acc6f9fe335

grep -Eq "^PLENARY_REV[[:space:]]*:?=[[:space:]]*${PLENARY}[[:space:]]*$" Makefile ||
    missing "Makefile: PLENARY_REV := ${PLENARY}"
grep -Eq "^TELESCOPE_REV[[:space:]]*:?=[[:space:]]*${TELESCOPE}[[:space:]]*$" Makefile ||
    missing "Makefile: TELESCOPE_REV := ${TELESCOPE}"
grep -Eq '^/?\.deps/?$' .gitignore || missing ".gitignore: .deps/"
grep -Eq '^lua-deps:' Makefile || missing "Makefile target lua-deps (fetch the pinned plugins into .deps/)"
grep -Eq '^lua-test:' Makefile || missing "Makefile target lua-test"
[ -f scripts/lua-test.sh ] || missing "scripts/lua-test.sh"
command -v nvim > /dev/null || missing "nvim on PATH (Neovim 0.12)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/pass" "$work/fail"

# The XDG dirs the developer really has: the run must not use them.
export HALI_REAL_XDG_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
export HALI_REAL_XDG_DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
export HALI_REAL_XDG_STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
export HALI_REAL_XDG_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}"

cat > "$work/pass/isolated_spec.lua" << 'LUA'
describe("the runner", function()
  it("uses temporary XDG directories, never the developer's own", function()
    local pairs_ = {
      { "config", "HALI_REAL_XDG_CONFIG" },
      { "data", "HALI_REAL_XDG_DATA" },
      { "state", "HALI_REAL_XDG_STATE" },
      { "cache", "HALI_REAL_XDG_CACHE" },
    }
    for _, p in ipairs(pairs_) do
      local real = vim.env[p[2]]
      local dir = vim.fn.stdpath(p[1])
      assert.is_false(vim.startswith(dir, real), p[1] .. " dir " .. dir .. " is under " .. real)
    end
  end)

  it("loads plenary and telescope", function()
    assert.is_truthy(pcall(require, "telescope"))
    assert.is_truthy(pcall(require, "plenary.path"))
  end)
end)
LUA
cat > "$work/fail/broken_spec.lua" << 'LUA'
describe("a broken spec", function()
  it("fails", function()
    assert.is_true(false)
  end)
end)
LUA

if grep -Eq '^lua-test:' Makefile; then
    out="$work/out"
    if ! timeout 600 make --no-print-directory lua-test LUA_SPECS="$work/pass" > "$out" 2>&1; then
        missing "'make lua-test' failed on a passing, isolated spec:"
        tail -n 20 "$out"
    fi
    if timeout 600 make --no-print-directory lua-test LUA_SPECS="$work/fail" > "$out" 2>&1; then
        missing "'make lua-test' exited 0 although a spec failed"
        tail -n 10 "$out"
    fi
    if ! timeout 600 make --no-print-directory lua-test > "$out" 2>&1; then
        missing "plain 'make lua-test' (LUA_SPECS defaults to spec/) failed:"
        tail -n 20 "$out"
    fi
else
    echo "(cannot run make lua-test: No rule to make target 'lua-test')"
fi

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: make lua-test is wired as specified"
