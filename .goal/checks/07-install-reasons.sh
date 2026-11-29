#!/usr/bin/env bash
# Review A4: why an install test failed must be visible. (a) A copy of the repo whose plugin breaks
# gives a multi-line reason: the runner's output has `fail:` lines and the reason, and never says
# "binary file matches" or "null byte" (a "\n" inside a written list item is a NUL byte). (b) A
# result file that holds a NUL byte (a fake nvim writes one) is still shown, as text.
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
trap 'rm -rf -- "$tmp"' EXIT

# A private copy of lazy.nvim: the install test must not touch the one in .deps.
src="${HALI_LAZY_DIR:-$root/.deps/lazy.nvim}"
if [ ! -f "$src/lua/lazy/init.lua" ]; then
    scripts/lua-deps.sh lazy > /dev/null 2>&1
    src="$root/.deps/lazy.nvim"
fi
[ -f "$src/lua/lazy/init.lua" ] || {
    echo "MISSING: a lazy.nvim checkout (HALI_LAZY_DIR, or scripts/lua-deps.sh lazy)"
    exit 1
}
cp -R "$src" "$tmp/lazy.nvim"

noisy() {
    grep -Eiq 'binary file|null byte|binary matches' <<< "$1"
}

# ---- (a) a broken plugin, a real init ---------------------------------------------------------

copy="$tmp/copy"
mkdir -p "$copy/scripts" "$copy/spec" "$copy/tests/snapshots"
cp -R plugin lua doc lazy.lua "$copy/"
cp scripts/lua-install-test.sh "$copy/scripts/"
cp -R spec/install spec/fixtures "$copy/spec/"
cp tests/snapshots/cli_find__describe_tags_json.snap "$copy/tests/snapshots/"
sed -i 's|^return M$|error("hali-install-test-boom: first line\\nsecond line")\nreturn M|' "$copy/lua/hali/health.lua"
git init -q "$copy"
out="$(cd "$copy" && HALI_LAZY_DIR="$tmp/lazy.nvim" scripts/lua-install-test.sh < /dev/null 2>&1)"
status=$?
plain="$(sed -E 's/\x1b\[[0-9;]*m//g' <<< "$out")"
[ "$status" -ne 0 ] || missing "(a) the runner exited 0 for a plugin whose health check raises"
grep -Eq '^fail: ' <<< "$plain" || missing "(a) the output has no 'fail:' line"
grep -Fq "hali-install-test-boom" <<< "$plain" || missing "(a) the output does not show the reason (hali-install-test-boom): ${plain: -600}"
! noisy "$plain" || missing "(a) the output says 'binary file matches' or 'null byte': $(grep -Ei 'binary file|null byte' <<< "$plain" | head -3)"
grep -Fq 'lua-install-test: lazy.nvim FAILED' <<< "$plain" || missing "(a) the output has no 'lua-install-test: lazy.nvim FAILED' line"

# ---- (b) a result file with a NUL byte --------------------------------------------------------

mkdir -p "$tmp/bin"
cat > "$tmp/bin/nvim" << 'FAKE'
#!/bin/sh
printf 'fail: first part\000hidden part\nfail: second reason\n' > "$HALI_INSTALL_RESULT"
exit 0
FAKE
chmod +x "$tmp/bin/nvim"
out="$(env PATH="$tmp/bin:$PATH" HALI_LAZY_DIR="$tmp/lazy.nvim" scripts/lua-install-test.sh < /dev/null 2>&1)"
plain="$(tr -d '\0' <<< "$out" | sed -E 's/\x1b\[[0-9;]*m//g')"
grep -Fq 'fail: first part' <<< "$plain" || missing "(b) the runner does not show a result line that holds a NUL byte"
grep -Fq 'fail: second reason' <<< "$plain" || missing "(b) the runner does not show the line after a NUL byte"
! noisy "$plain" || missing "(b) the output says 'binary file matches' or 'null byte'"

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: a failed install test shows its reasons as text"
