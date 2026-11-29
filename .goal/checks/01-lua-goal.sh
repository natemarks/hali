#!/usr/bin/env bash
# Goal map 5a: the Lua goal specs in spec-goal/ pass through `make lua-test LUA_SPECS=spec-goal`,
# and the settle wiring that later moves them to spec/ is in the Makefile.
# Needs nvim 0.12 and plenary/telescope (HALI_PLENARY_DIR / HALI_TELESCOPE_DIR, else .deps/).
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

grep -Eq '^GOAL_TAG_PATHS[[:space:]]*:=[[:space:]]*spec-goal[[:space:]]*$' Makefile ||
    missing "Makefile line 'GOAL_TAG_PATHS := spec-goal'"
grep -Fxq 'GOAL_SETTLE_MV := s\#^spec-goal/\#spec/\#' Makefile ||
    missing "Makefile line 'GOAL_SETTLE_MV := s\\#^spec-goal/\\#spec/\\#'"

command -v nvim > /dev/null || missing "nvim on PATH (Neovim 0.12)"

specs=(command setup cli entry open readonly)
for name in "${specs[@]}"; do
    [ -f "spec-goal/${name}_spec.lua" ] || missing "spec-goal/${name}_spec.lua"
done

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
if timeout 900 make --no-print-directory lua-test LUA_SPECS=spec-goal > "$log" 2>&1; then
    status=0
else
    status=$?
    missing "'make lua-test LUA_SPECS=spec-goal' exited $status"
fi

# Plenary prints one `Failed : n` and one `Errors : n` line per spec file.
plain="$(sed -E 's/\x1b\[[0-9;]*m//g' "$log")"
for name in "${specs[@]}"; do
    grep -Eq "^Testing:.*/${name}_spec\.lua" <<< "$plain" ||
        missing "no result for spec-goal/${name}_spec.lua in the make lua-test output"
done
if grep -Eq '^(Failed|Errors)[[:space:]]*:[[:space:]]*[1-9]' <<< "$plain"; then
    missing "failing or erroring specs:"
    grep -E '^(Fail|Error)\b|^(Failed|Errors)[[:space:]]*:[[:space:]]*[1-9]' <<< "$plain" | head -40
fi
[ "$(grep -Ec '^Failed[[:space:]]*:[[:space:]]*0' <<< "$plain")" -eq "${#specs[@]}" ] ||
    missing "every spec file must report 'Failed : 0' (${#specs[@]} files)"
[ "$(grep -Ec '^Errors[[:space:]]*:[[:space:]]*0' <<< "$plain")" -eq "${#specs[@]}" ] ||
    missing "every spec file must report 'Errors : 0' (${#specs[@]} files)"

if [ "$failed" -ne 0 ]; then
    echo "--- last lines of the make lua-test output:"
    tail -n 15 "$log"
    exit 1
fi
echo "ok: the goal specs pass through make lua-test"
