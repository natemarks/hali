#!/usr/bin/env bash
# Goal map 16 (reviewer 2): when the fetch in scripts/lua-deps.sh fails, no half-initialised
# .deps/<x> stays behind, and a retry is not blocked. The script has no URL override, so the
# URLs are redirected with git's own config (GIT_CONFIG_COUNT env, `url.<base>.insteadOf`) in a
# throwaway repository holding a copy of the script. No network, no production code edited.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

[ -f scripts/lua-deps.sh ] || {
    echo "MISSING: scripts/lua-deps.sh"
    exit 1
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

# A throwaway repository with a copy of the script (it works in `git rev-parse --show-toplevel`).
repo="$work/repo"
mkdir -p "$repo/scripts"
cp scripts/lua-deps.sh "$repo/scripts/lua-deps.sh"
git -C "$repo" init --quiet

# Two local sources, standing in for the two GitHub repositories.
mksource() {
    git init --quiet "$1"
    git -C "$1" commit --quiet --allow-empty -m "pinned $(basename "$1")"
    git -C "$1" rev-parse HEAD
}
plenary_rev="$(mksource "$work/src/nvim-lua/plenary.nvim")"
telescope_rev="$(mksource "$work/src/nvim-telescope/telescope.nvim")"

run() { # run <insteadOf target for the github.com base>
    (
        cd "$repo" || exit 1
        unset HALI_PLENARY_DIR HALI_TELESCOPE_DIR
        export PLENARY_REV="$plenary_rev" TELESCOPE_REV="$telescope_rev"
        export GIT_CONFIG_COUNT=1
        export GIT_CONFIG_KEY_0="url.$1.insteadOf"
        export GIT_CONFIG_VALUE_0="https://github.com/"
        timeout 60 bash scripts/lua-deps.sh
    )
}

# 1. The fetch fails: the script fails, and leaves nothing behind.
if run "file://$work/unreachable/" > "$work/out1" 2>&1; then
    missing "lua-deps.sh succeeded although every fetch URL was unreachable"
fi
for dep in plenary.nvim telescope.nvim; do
    if [ -e "$repo/.deps/$dep" ]; then
        missing ".deps/$dep was left behind after a failed fetch: $(find "$repo/.deps/$dep" -maxdepth 1 | tr '\n' ' ')"
    fi
done

# 2. A retry with reachable sources works (not blocked by what the failure left, if anything).
if ! run "file://$work/src/" > "$work/out2" 2>&1; then
    missing "a retry with reachable sources failed: $(tail -n 3 "$work/out2" | tr '\n' ' ')"
fi
for pair in "plenary.nvim:$plenary_rev" "telescope.nvim:$telescope_rev"; do
    dep="${pair%%:*}"
    rev="${pair#*:}"
    [ "$(git -C "$repo/.deps/$dep" rev-parse HEAD 2> /dev/null)" = "$rev" ] ||
        missing ".deps/$dep is not at $rev after a good fetch"
done

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: a failed lua-deps fetch leaves nothing behind and a retry works"
