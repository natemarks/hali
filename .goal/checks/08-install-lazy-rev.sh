#!/usr/bin/env bash
# Review A6: when HALI_LAZY_DIR (or the checkout) is not at LAZY_REV, the runner warns: a line with
# `WARN` and `LAZY_REV`. At the pinned commit there is no such line. A fake nvim stands in, so
# nothing is installed.
set -uo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

command -v git > /dev/null || {
    echo "MISSING: git on PATH"
    exit 1
}

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

rev="$(sed -nE 's/^LAZY_REV[[:space:]]*:?=[[:space:]]*([0-9a-f]{40}).*$/\1/p' Makefile | head -n 1)"
[ -n "$rev" ] || {
    echo "MISSING: Makefile: no LAZY_REV"
    exit 1
}

src="${HALI_LAZY_DIR:-$root/.deps/lazy.nvim}"
if [ ! -f "$src/lua/lazy/init.lua" ]; then
    scripts/lua-deps.sh lazy > /dev/null 2>&1
    src="$root/.deps/lazy.nvim"
fi
[ -f "$src/lua/lazy/init.lua" ] || {
    echo "MISSING: a lazy.nvim checkout (HALI_LAZY_DIR, or scripts/lua-deps.sh lazy)"
    exit 1
}
mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/nvim"
chmod +x "$tmp/bin/nvim"

# A copy at another commit than LAZY_REV.
cp -R "$src" "$tmp/other"
git -C "$tmp/other" checkout -q --detach "$(git -C "$tmp/other" rev-parse HEAD)" 2> /dev/null
git -C "$tmp/other" -c user.name=t -c user.email=t@invalid -c commit.gpgSign=false commit -q --allow-empty -m "another commit"
[ "$(git -C "$tmp/other" rev-parse HEAD)" != "$rev" ] || missing "(setup) the copy is still at LAZY_REV"

out="$(env PATH="$tmp/bin:$PATH" LAZY_REV="$rev" HALI_LAZY_DIR="$tmp/other" scripts/lua-install-test.sh < /dev/null 2>&1)"
warn="$(grep -E 'WARN' <<< "$out" | grep -F 'LAZY_REV')"
[ -n "$warn" ] || missing "HALI_LAZY_DIR at another commit than LAZY_REV: no line with WARN and LAZY_REV in the output: ${out:0:300}"

# A copy at LAZY_REV: no warning.
if [ "$(git -C "$src" rev-parse HEAD)" = "$rev" ]; then
    cp -R "$src" "$tmp/pinned"
    out="$(env PATH="$tmp/bin:$PATH" LAZY_REV="$rev" HALI_LAZY_DIR="$tmp/pinned" scripts/lua-install-test.sh < /dev/null 2>&1)"
    ! grep -Eq 'WARN' <<< "$out" || missing "HALI_LAZY_DIR at LAZY_REV: the runner warns anyway"
fi

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: the runner warns when lazy.nvim is not at LAZY_REV"
