#!/usr/bin/env bash
# Goal map 10: CI and the pins. The lua-test job runs `make lua-install-test` after the Neovim
# setup; every `uses:` is pinned by a 40-hex SHA; checkouts keep no credentials; the workflow
# reads only; the Makefile pins lazy.nvim by a 40-hex LAZY_REV (v11.17.5); and scripts/lua-deps.sh
# fetches lazy.nvim only on request and honours HALI_LAZY_DIR.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

workflow=.github/workflows/static-check.yml
LAZY_PIN=85c7ff3711b730b4030d03144f6db6375044ae82

# ---- the workflow -----------------------------------------------------------------------------

[ -f "$workflow" ] || missing "$workflow"

# The lua-test job: from `  lua-test:` up to the next job.
job="$(awk '
    /^  lua-test:/ { on = 1; print; next }
    on && /^  [A-Za-z0-9_-]+:/ { exit }
    on { print }
' "$workflow")"
[ -n "$job" ] || missing "$workflow: no lua-test job"

# A hung job is cut off: the lua-test job has its own timeout.
grep -Eq '^[[:space:]]+timeout-minutes:[[:space:]]*15[[:space:]]*$' <<< "$job" ||
    missing "$workflow: the lua-test job has no 'timeout-minutes: 15'"

setup_line="$(grep -n 'rhysd/action-setup-vim@' <<< "$job" | head -n 1 | cut -d: -f1)"
install_line="$(grep -nE '^[[:space:]]*run:[[:space:]]*make lua-install-test[[:space:]]*$' <<< "$job" | head -n 1 | cut -d: -f1)"
[ -n "$install_line" ] || missing "$workflow: the lua-test job has no step running 'make lua-install-test'"
if [ -n "$install_line" ] && [ -n "$setup_line" ]; then
    [ "$install_line" -gt "$setup_line" ] ||
        missing "$workflow: 'make lua-install-test' must come after the Neovim setup"
fi
grep -Eq '^[[:space:]]*run:[[:space:]]*make lua-test[[:space:]]*$' <<< "$job" ||
    missing "$workflow: the lua-test job no longer runs 'make lua-test'"

# Every `uses:` is pinned by a 40-hex commit SHA.
uses="$(grep -E '^[[:space:]]*-?[[:space:]]*uses:' "$workflow")"
[ -n "$uses" ] || missing "$workflow: no uses: lines found"
while IFS= read -r line; do
    [ -n "$line" ] || continue
    grep -Eq 'uses:[[:space:]]*[^[:space:]@]+@[0-9a-f]{40}([[:space:]]|$)' <<< "$line" ||
        missing "$workflow: a uses: line is not pinned by a 40-hex SHA: $line"
done <<< "$uses"

# Every checkout drops its credentials.
checkouts="$(grep -c 'uses: actions/checkout@' "$workflow")"
persist="$(grep -Ec '^[[:space:]]*persist-credentials:[[:space:]]*false[[:space:]]*$' "$workflow")"
[ "$checkouts" -ge 1 ] && [ "$persist" -eq "$checkouts" ] ||
    missing "$workflow: $checkouts checkout(s) but $persist 'persist-credentials: false'"

# The workflow's permissions: contents: read, and nothing writes.
perm="$(awk '/^permissions:/ { on = 1; print; next } on && /^[^[:space:]]/ { exit } on { print }' "$workflow")"
[ "$(tr -d ' \n' <<< "$perm")" = "permissions:contents:read" ] ||
    missing "$workflow: the top-level permissions are not exactly 'contents: read'"
if grep -Eq '^[[:space:]]+permissions:|:[[:space:]]*write([[:space:]]|$)' "$workflow"; then
    missing "$workflow: a job sets its own permissions, or a scope is write"
fi

# ---- the Makefile pin -------------------------------------------------------------------------

rev="$(sed -nE 's/^LAZY_REV[[:space:]]*:?=[[:space:]]*([^[:space:]#]*).*$/\1/p' Makefile | head -n 1)"
if [ -z "$rev" ]; then
    missing "Makefile: no LAZY_REV"
elif ! [[ "$rev" =~ ^[0-9a-f]{40}$ ]]; then
    missing "Makefile: LAZY_REV is not 40 lower-case hex digits: $rev"
elif [ "$rev" != "$LAZY_PIN" ]; then
    missing "Makefile: LAZY_REV is $rev, not the lazy.nvim v11.17.5 commit $LAZY_PIN"
fi
grep -E '^export[[:space:]]' Makefile | grep -q 'LAZY_REV' ||
    missing "Makefile: LAZY_REV is not exported (never spliced into a recipe)"
grep -E '^export[[:space:]]' Makefile | grep -q 'HALI_LAZY_DIR' ||
    missing "Makefile: HALI_LAZY_DIR is not exported"
grep -Eq '^lua-install-test:' Makefile || missing "Makefile: no lua-install-test target"
grep -Fq 'lua-deps.sh lazy' Makefile ||
    missing "Makefile: lua-install-test does not fetch lazy.nvim through scripts/lua-deps.sh lazy"
# lua-test and lua-deps must not start fetching lazy.nvim.
if awk '/^lua-test:/ { on = 1; next } on && /^[^[:space:]]/ { exit } on { print }' Makefile | grep -Fq 'lazy'; then
    missing "Makefile: the lua-test recipe must not fetch lazy.nvim"
fi

# ---- scripts/lua-deps.sh ----------------------------------------------------------------------

deps=scripts/lua-deps.sh
for fact in LAZY_REV HALI_LAZY_DIR "https://github.com/folke/lazy.nvim" ".deps/lazy.nvim"; do
    grep -Fq -- "$fact" "$deps" || missing "$deps: no $fact"
done

# Behaviour. The plenary and telescope dirs are named, so nothing is fetched for them; the
# revision is garbage, so any fetch of lazy.nvim would fail loudly instead of reaching the network.
run_deps() {
    local envs=() args=() arg
    for arg in "$@"; do
        case "$arg" in
        *=*) envs+=("$arg") ;;
        *) args+=("$arg") ;;
        esac
    done
    env -i PATH="$PATH" HOME="${HOME:-/}" HALI_PLENARY_DIR=/nonexistent/plenary \
        HALI_TELESCOPE_DIR=/nonexistent/telescope LAZY_REV=not-a-revision PLENARY_REV=x TELESCOPE_REV=x \
        "${envs[@]}" "$deps" "${args[@]}"
}
out="$(run_deps 2>&1)"
status=$?
[ "$status" -eq 0 ] || missing "$deps with no argument fetches lazy.nvim (exit $status): $out"

out="$(run_deps HALI_LAZY_DIR=/nonexistent/lazy 2>&1)"
status=$?
[ "$status" -eq 0 ] || missing "$deps with HALI_LAZY_DIR set and no argument fails (exit $status): $out"

out="$(run_deps HALI_LAZY_DIR=/nonexistent/lazy lazy 2>&1)"
status=$?
[ "$status" -eq 0 ] || missing "$deps lazy with HALI_LAZY_DIR set must fetch nothing (exit $status): $out"

out="$(run_deps lazy 2>&1)"
status=$?
if [ "$status" -eq 0 ]; then
    missing "$deps lazy with a bad LAZY_REV and no HALI_LAZY_DIR must fail, not fetch"
elif ! grep -Fq '40' <<< "$out"; then
    missing "$deps lazy with a bad LAZY_REV must say the revision needs 40 hex digits: $out"
fi
# A bad argument is refused.
out="$(run_deps nonsense 2>&1)"
status=$?
[ "$status" -ne 0 ] || missing "$deps nonsense must be refused"

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: CI runs lua-install-test, every action is pinned, LAZY_REV is the v11.17.5 commit"
