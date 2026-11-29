#!/usr/bin/env bash
# Goal map 4h, 5g: the docs match the wiring. Spec §5.3 states the launchable refusal (#185),
# spec §13.2 no longer puts lua-test in static, AGENTS.md no longer says lua-test is pending.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

spec=docs/spec.md

# §5.3 Who opens: from its heading to the next heading or rule.
section="$(awk '/^### 5\.3 /{ on = 1; next } on && /^(#|---)/ { exit } on { print }' "$spec")"
grep -Fq 'x-desktop' <<< "$section" ||
    missing "$spec §5.3 does not state that launchable media types (application/x-desktop, ...) never reach the OS opener"
grep -Eiq 'vim\.ui\.open' <<< "$section" || missing "$spec §5.3 lost its vim.ui.open sentence"

# §13.2: the static row.
row="$(grep -E '^\| .static. \|' "$spec" || true)"
[ -n "$row" ] || missing "$spec §13.2 has no \`static\` row"
if grep -Fq 'lua-test' <<< "$row"; then
    missing "$spec §13.2: the \`static\` row still lists lua-test: $row"
fi
grep -Eq 'stylua' <<< "$row" || missing "$spec §13.2: the \`static\` row does not list stylua"
check_row="$(grep -E '^\| .static-check. \|' "$spec" || true)"
[ -n "$check_row" ] || missing "$spec §13.2 has no \`static-check\` row"
grep -Fq 'lua-test' <<< "$check_row" && missing "$spec §13.2: the static-check row lists lua-test"

# AGENTS.md.
if grep -Fq 'arrives with its ticket' AGENTS.md; then
    missing "AGENTS.md still says make lua-test 'arrives with its ticket'"
fi
grep -Fq '.deps/' AGENTS.md || missing "AGENTS.md: say that lua-test fetches pinned plugins into .deps/"
grep -Eq '0\.12' AGENTS.md || missing "AGENTS.md: say that lua-test needs Neovim 0.12"


# reviewer 9: the §12 layout line for lua/hali/ lists the modules that exist now.
layout="$(grep -E '^[│├└ ─]*lua/hali/' "$spec" | head -n 1)"
if [ -z "$layout" ]; then
    missing "$spec §12: no 'lua/hali/' layout line"
else
    for module in init config cli entry open pickers; do
        grep -Eq "(^|[^a-z_])${module}([^a-z_]|$)" <<< "${layout#*#}" ||
            missing "$spec §12: the lua/hali/ line does not list '${module}': $layout"
    done
fi

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: the docs match the wiring"
