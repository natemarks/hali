#!/usr/bin/env bash
# Review finding: `make lua-install-test` can be run again. lazy.nvim started from .deps/lazy.nvim
# in place writes doc/tags there, so the next run's fetch sees a modified tree. (1) With
# HALI_LAZY_DIR unset, two runs in a row both print the OK lines and leave `git status
# --porcelain --ignored` of .deps/lazy.nvim empty. (2) With HALI_LAZY_DIR naming a throwaway copy,
# the copy is byte-for-byte unchanged afterwards: the developer's real lazy dir is never written.
# The check cleans .deps/lazy.nvim afterwards (and removes it when it did not exist before).
set -uo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

for tool in nvim git; do
    command -v "$tool" > /dev/null || {
        echo "MISSING: $tool on PATH"
        exit 1
    }
done

tmp="$(mktemp -d)"
deps=.deps/lazy.nvim
existed=0
[ -e "$deps" ] && existed=1
cleanup() {
    if [ "$existed" -eq 0 ]; then
        rm -rf -- "$deps"
    elif [ -d "$deps/.git" ]; then
        git -C "$deps" clean -fdxq
        git -C "$deps" checkout -q -- .
    fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT

# A clean copy to work on: from HALI_LAZY_DIR when set, else the pinned checkout.
src="${HALI_LAZY_DIR:-$root/$deps}"
if [ ! -f "$src/lua/lazy/init.lua" ]; then
    scripts/lua-deps.sh lazy > /dev/null 2>&1
    src="$root/$deps"
fi
[ -f "$src/lua/lazy/init.lua" ] || {
    echo "MISSING: a lazy.nvim checkout (HALI_LAZY_DIR, or scripts/lua-deps.sh lazy)"
    exit 1
}

# ---- (2) a throwaway copy named by HALI_LAZY_DIR ----------------------------------------------

cp -R "$src" "$tmp/lazy.nvim"
git -C "$tmp/lazy.nvim" clean -fdxq
git -C "$tmp/lazy.nvim" checkout -q -- .
snapshot() {
    (cd "$1" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 sha256sum)
}
before="$(snapshot "$tmp/lazy.nvim")"
out="$(env HALI_LAZY_DIR="$tmp/lazy.nvim" make --no-print-directory lua-install-test < /dev/null 2>&1)"
status=$?
[ "$status" -eq 0 ] || missing "(2) make lua-install-test with HALI_LAZY_DIR exited $status: $(tail -n 5 <<< "$out")"
after="$(snapshot "$tmp/lazy.nvim")"
[ "$before" = "$after" ] || missing "(2) the lazy.nvim named by HALI_LAZY_DIR was changed: $(diff <(echo "$before") <(echo "$after") | head -5)"
dirty="$(git -C "$tmp/lazy.nvim" status --porcelain --ignored)"
[ -z "$dirty" ] || missing "(2) the lazy.nvim named by HALI_LAZY_DIR is dirty afterwards: $dirty"

# ---- (1) .deps/lazy.nvim, two runs ------------------------------------------------------------

for run in 1 2; do
    out="$(env -u HALI_LAZY_DIR make --no-print-directory lua-install-test < /dev/null 2>&1)"
    status=$?
    plain="$(sed -E 's/\x1b\[[0-9;]*m//g' <<< "$out")"
    [ "$status" -eq 0 ] || missing "(1) run $run: make lua-install-test exited $status: $(tail -n 4 <<< "$plain")"
    grep -Fq 'lua-install-test: lazy.nvim OK' <<< "$plain" || missing "(1) run $run: no 'lua-install-test: lazy.nvim OK' line"
    grep -Fq 'lua-install-test: vim.pack OK' <<< "$plain" || missing "(1) run $run: no 'lua-install-test: vim.pack OK' line"
done
dirty="$(git -C "$deps" status --porcelain --ignored)"
[ -z "$dirty" ] || missing "(1) $deps is not clean after two runs: $dirty"

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: make lua-install-test runs twice, and never writes into a lazy.nvim checkout"
