#!/usr/bin/env bash
# Goal map 5c, 5d: stylua 2.6.0 is wired into static (format) and static-check (check) behind a
# version guard; unit, static and static-check never need Neovim or run lua-test.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

# The prerequisites make has for a target.
prereqs() {
    make -qp 2> /dev/null | awk -v t="$1:" '$1 == t { $1 = ""; print; exit }'
}

[ -f .stylua.toml ] || missing ".stylua.toml"
grep -Eq '^STYLUA_VERSION[[:space:]]*:?=[[:space:]]*2\.6\.0[[:space:]]*$' Makefile ||
    missing "Makefile: STYLUA_VERSION := 2.6.0"
grep -Eq '^stylua:' Makefile || missing "Makefile target stylua (format; part of static)"
grep -Eq '^stylua-check:' Makefile || missing "Makefile target stylua-check (part of static-check)"

# 5c: where stylua sits.
grep -qw 'stylua' <<< "$(prereqs static)" || missing "static does not depend on stylua"
grep -qw 'stylua-check' <<< "$(prereqs static-check)" || missing "static-check does not depend on stylua-check"

# 5d: no Neovim in the gate.
for target in unit static static-check; do
    if grep -Eqw 'lua-test|lua-deps' <<< "$(prereqs "$target")"; then
        missing "$target depends on lua-test or lua-deps"
    fi
done
dry="$(make -n static static-check unit 2> /dev/null)"
if grep -Eqw 'nvim|lua-test|lua-deps|scripts/lua-test.sh' <<< "$dry"; then
    missing "static, static-check or unit would run nvim, lua-test or lua-deps:"
    grep -Ew 'nvim|lua-test|lua-deps|scripts/lua-test.sh' <<< "$dry" | head -5
fi

# The fake hali is shell: shellcheck covers it.
make -n shellcheck 2> /dev/null | grep -Fq 'spec/fixtures/hali' ||
    missing "the shellcheck target does not cover spec/fixtures/hali"
[ -x spec/fixtures/hali ] || missing "spec/fixtures/hali is not executable"

# stylua-check passes with the pinned version and is refused for any other (the guard).
if grep -Eq '^stylua-check:' Makefile; then
    if ! command -v stylua > /dev/null; then
        missing "stylua 2.6.0 on PATH (cargo install stylua --locked --version 2.6.0)"
    else
        out="$(make --no-print-directory stylua-check 2>&1)" ||
            missing "make stylua-check fails: $(tail -n 8 <<< "$out")"
        if make --no-print-directory stylua-check STYLUA_VERSION=0.0.1 > /dev/null 2>&1; then
            missing "make stylua-check ignores a wrong STYLUA_VERSION (no version guard)"
        fi
    fi
fi

# Every locked Lua file is already formatted, so make static never rewrites it later.
if command -v stylua > /dev/null && [ "$(stylua --version 2> /dev/null)" = "stylua 2.6.0" ]; then
    stylua --check --config-path .stylua.toml spec spec-goal > /dev/null 2>&1 ||
        missing "spec/ or spec-goal/ is not formatted by stylua 2.6.0"
fi

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: stylua is wired into static and static-check, and Neovim stays out of the gate"
