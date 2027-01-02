#!/usr/bin/env bash
# Goal map 5-6: the Lua goal spec in spec-goal/ passes through `make lua-test LUA_SPECS=spec-goal`.
# A regression pin: the plugin already ignores unknown keys. `make goal-settle` moves spec-goal/
# to spec/ (GOAL_TAG_PATHS, GOAL_SETTLE_MV).
# Needs nvim 0.12 and plenary/telescope (HALI_PLENARY_DIR / HALI_TELESCOPE_DIR, else .deps/).
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

if [ ! -f spec-goal/unknown_keys_spec.lua ]; then
    echo "MISSING: spec-goal/unknown_keys_spec.lua"
    exit 1
fi

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
failed=0
if ! timeout 900 make --no-print-directory lua-test LUA_SPECS=spec-goal > "$log" 2>&1; then
    echo "MISSING: 'make lua-test LUA_SPECS=spec-goal' passing"
    failed=1
fi

plain="$(sed -E 's/\x1b\[[0-9;]*m//g' "$log")"
grep -Eq '^Testing:.*/unknown_keys_spec\.lua' <<< "$plain" || {
    echo "MISSING: a result for spec-goal/unknown_keys_spec.lua"
    failed=1
}
for counter in Failed Errors; do
    grep -Eq "^${counter}[[:space:]]*:[[:space:]]*0" <<< "$plain" || {
        echo "MISSING: '$counter : 0' in the spec output"
        failed=1
    }
done

if [ "$failed" -ne 0 ]; then
    tail -n 30 "$log"
    exit 1
fi
echo "ok: the goal spec passes"
