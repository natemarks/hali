#!/usr/bin/env bash
# Goal map 7 (security A1): scripts/lua-test.sh takes LUA_SPECS only as an existing directory
# named with [A-Za-z0-9._/-]; anything else exits 2 and creates nothing. Valid directories (with
# specs, the default, empty) keep working.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

[ -f scripts/lua-test.sh ] || {
    echo "MISSING: scripts/lua-test.sh"
    exit 1
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/target" "$work/empty" "$work/ok"
cat > "$work/ok/fine_spec.lua" << 'LUA'
describe("fine", function()
  it("passes", function()
    assert.is_true(true)
  end)
end)
LUA

# reject <label> <value>: the script must exit 2, and the target dir must stay empty.
reject() {
    local label="$1" value="$2" code
    LUA_SPECS="$value" timeout 20 bash scripts/lua-test.sh > "$work/out" 2>&1
    code=$?
    [ "$code" -eq 2 ] || missing "LUA_SPECS ($label) exited $code, want 2: $(tail -n 3 "$work/out" | tr '\n' ' ')"
    if [ -n "$(ls -A "$work/target")" ]; then
        missing "LUA_SPECS ($label) created: $(find "$work/target" -mindepth 1 | tr '\n' ' ')"
        rm -rf "${work:?}/target"
        mkdir "$work/target"
    fi
}

reject "backtick injection" '`id>'"$work"'/target/p1`'
reject "Lua long-string injection" 'spec]]..os.execute([['"id>$work"'/target/p2]])..[['
reject "percent" 'spec%'
reject "hash" 'spec#x'
# shellcheck disable=SC2016
reject "dollar" 'spec$HOME'
# shellcheck disable=SC2088
reject "tilde" '~/spec'
reject "space" "$work/ok x"
reject "nonexistent" 'nope'
reject "nonexistent absolute" "$work/does-not-exist"

# Valid values keep working (needs the plugins: make lua-deps / HALI_*_DIR as for lua-test).
if grep -Eq '^lua-test:' Makefile; then
    for case in "ok:$work/ok" "empty:$work/empty" "default:"; do
        label="${case%%:*}"
        value="${case#*:}"
        if [ "$label" = default ]; then
            timeout 600 make --no-print-directory lua-test > "$work/out" 2>&1
        else
            timeout 600 make --no-print-directory lua-test LUA_SPECS="$value" > "$work/out" 2>&1
        fi || missing "valid LUA_SPECS ($label) failed: $(tail -n 5 "$work/out" | tr '\n' ' ')"
    done
fi

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: lua-test.sh validates LUA_SPECS"
