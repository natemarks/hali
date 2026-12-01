#!/usr/bin/env bash
# Fetch the pinned plenary.nvim and telescope.nvim into .deps/ (dev and CI only).
# HALI_PLENARY_DIR / HALI_TELESCOPE_DIR name an existing copy instead: nothing is fetched then.
# Reads PLENARY_REV and TELESCOPE_REV from the environment (make exports them).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

# fetch <url> <rev> <dir>: leave <dir> a clean checkout of exactly <rev>, verified with rev-parse.
# A failed fetch removes the <dir> it created, so a retry starts afresh.
fetch() {
    local url="$1" rev="$2" dir="$3"
    if ! [[ "$rev" =~ ^[0-9a-f]{40}$ ]]; then
        echo "error: the pinned revision for $dir must be 40 lower-case hex digits, not '$rev'" >&2
        exit 1
    fi
    if [ -d "$dir/.git" ] && [ "$(git -C "$dir" rev-parse HEAD 2> /dev/null)" = "$rev" ]; then
        if [ -n "$(git -C "$dir" status --porcelain --ignored 2> /dev/null)" ]; then
            echo "error: $dir is at $rev but its working tree is modified; remove it and retry" >&2
            exit 1
        fi
        return 0
    fi
    if [ -e "$dir" ]; then
        echo "error: $dir exists but is not at $rev; remove it and retry" >&2
        exit 1
    fi
    mkdir -p -- "$dir"
    if ! git -C "$dir" init --quiet ||
        ! git -C "$dir" fetch --quiet --depth 1 "$url" "$rev" ||
        ! git -C "$dir" checkout --quiet --detach FETCH_HEAD ||
        [ "$(git -C "$dir" rev-parse HEAD)" != "$rev" ]; then
        rm -rf -- "$dir"
        echo "error: could not fetch $url at $rev into $dir" >&2
        exit 1
    fi
}

if [ -z "${HALI_PLENARY_DIR:-}" ]; then
    fetch https://github.com/nvim-lua/plenary.nvim "${PLENARY_REV:-}" .deps/plenary.nvim
fi
if [ -z "${HALI_TELESCOPE_DIR:-}" ]; then
    fetch https://github.com/nvim-telescope/telescope.nvim "${TELESCOPE_REV:-}" .deps/telescope.nvim
fi
