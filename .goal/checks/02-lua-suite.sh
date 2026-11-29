#!/usr/bin/env bash
# Goal map 12: the suite in spec/ (the #29 to #31 specs, with this goal's edits: the (18) block of
# vocab_hardening_spec.lua now asserts the vim.ui.select fallback, and the find bodies of
# post_settle_vocab_spec.lua carry schema_version 1) still passes through `make lua-test`.
# A guard: it fails today only on the edited (18) block.
# Needs nvim 0.12 and plenary/telescope (HALI_PLENARY_DIR / HALI_TELESCOPE_DIR, else .deps/).
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

command -v nvim > /dev/null || missing "nvim on PATH (Neovim 0.12)"

files="$(find spec -maxdepth 1 -name '*_spec.lua' -type f | wc -l)"
[ "$files" -ge 27 ] || missing "spec/ holds $files spec files; the #29 to #31 suite has 27"

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
if timeout 900 make --no-print-directory lua-test > "$log" 2>&1; then
    status=0
else
    status=$?
    missing "'make lua-test' exited $status"
fi

plain="$(sed -E 's/\x1b\[[0-9;]*m//g' "$log")"
if grep -Eq '^(Failed|Errors)[[:space:]]*:[[:space:]]*[1-9]' <<< "$plain"; then
    missing "failing or erroring specs:"
    grep -E '^(Fail|Error)\b|^(Failed|Errors)[[:space:]]*:[[:space:]]*[1-9]' <<< "$plain" | head -40
fi
[ "$(grep -Ec '^Failed[[:space:]]*:[[:space:]]*0' <<< "$plain")" -eq "$files" ] ||
    missing "every spec file must report 'Failed : 0' ($files files)"
[ "$(grep -Ec '^Errors[[:space:]]*:[[:space:]]*0' <<< "$plain")" -eq "$files" ] ||
    missing "every spec file must report 'Errors : 0' ($files files)"
grep -Fq 'without Telescope (18)' <<< "$plain" ||
    missing "the (18) block of vocab_hardening_spec.lua is not in the output"

if [ "$failed" -ne 0 ]; then
    echo "--- last lines of the make lua-test output:"
    tail -n 15 "$log"
    exit 1
fi
echo "ok: the existing suite passes through make lua-test"
