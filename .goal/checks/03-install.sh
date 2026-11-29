#!/usr/bin/env bash
# Goal map 6: `make lua-install-test` installs hali.nvim through lazy.nvim (pinned) and through
# vim.pack, from the README lines, offline; each init (spec/install/lazy_init.lua and
# pack_init.lua, goal-owned) asserts `:Hali`, `:checkhealth hali` and `:help hali`. This check
# runs the target, then reads what it printed and left behind.
# Needs nvim 0.12, git and lazy.nvim (HALI_LAZY_DIR, else .deps/lazy.nvim, fetched by
# scripts/lua-deps.sh lazy). Neither plenary nor telescope is needed.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

command -v nvim > /dev/null || missing "nvim on PATH (Neovim 0.12)"
command -v git > /dev/null || missing "git on PATH"
for init in spec/install/lazy_init.lua spec/install/pack_init.lua; do
    [ -f "$init" ] || missing "$init"
done
grep -Eq '^lua-install-test:' Makefile || missing "a lua-install-test target in the Makefile"
grep -Eq '^\.PHONY:.*\blua-install-test\b' Makefile || missing "lua-install-test in a .PHONY line of the Makefile"

before="$(git status --porcelain)"
log="$(mktemp)"
copy=""
trap 'rm -f "$log"; [ -z "$copy" ] || rm -rf -- "$copy"' EXIT
# Never run lazy.nvim in a developer's own lazy dir: it writes doc/tags there (09 checks that
# the runner itself does not). A named dir is used through a throwaway copy.
if [ -n "${HALI_LAZY_DIR:-}" ] && [ -d "$HALI_LAZY_DIR" ]; then
    copy="$(mktemp -d)"
    cp -R "$HALI_LAZY_DIR/." "$copy/"
    export HALI_LAZY_DIR="$copy"
fi
if timeout 300 make --no-print-directory lua-install-test < /dev/null > "$log" 2>&1; then
    status=0
else
    status=$?
    missing "'make lua-install-test' exited $status"
fi
plain="$(sed -E 's/\x1b\[[0-9;]*m//g' "$log")"

grep -Fq 'lua-install-test: lazy.nvim OK' <<< "$plain" ||
    missing "the output has no line 'lua-install-test: lazy.nvim OK'"
grep -Fq 'lua-install-test: vim.pack OK' <<< "$plain" ||
    missing "the output has no line 'lua-install-test: vim.pack OK'"
if grep -Eq '^fail: ' <<< "$plain"; then
    missing "an init reported a failure:"
    grep -E '^fail: ' <<< "$plain" | head -20
fi

# It leaves the checkout as it was: lazy.nvim's helptags, git's scratch repo and every install
# live under a temporary directory.
after="$(git status --porcelain)"
[ "$before" = "$after" ] || missing "git status changed during make lua-install-test:
$(diff <(echo "$before") <(echo "$after"))"
[ ! -e doc/tags ] || missing "doc/tags was written into the checkout"

# The README line is the whole point: the inits must carry it verbatim.
grep -Fq 'require("lazy").setup({ { "natemarks/hali", version = "*" } }' spec/install/lazy_init.lua ||
    missing "spec/install/lazy_init.lua does not use the README lazy.nvim line"
grep -Fq 'src = "https://github.com/natemarks/hali", version = vim.version.range("0.x")' spec/install/pack_init.lua ||
    missing "spec/install/pack_init.lua does not use the README vim.pack line"

if [ "$failed" -ne 0 ]; then
    echo "--- last lines of the make lua-install-test output:"
    tail -n 15 "$log"
    exit 1
fi
echo "ok: make lua-install-test installs through lazy.nvim and vim.pack"
