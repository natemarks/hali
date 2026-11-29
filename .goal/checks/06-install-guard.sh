#!/usr/bin/env bash
# Review A2/A3: the install inits refuse to run unless ALL of XDG_{CONFIG,DATA,STATE,CACHE}_HOME,
# GIT_CONFIG_GLOBAL and HALI_INSTALL_RESULT are set and lie under ONE scratch directory named
# hali-install-test.* (a clear message, exit status not 0, nothing written); the runner starts
# nvim with `-i NONE` (no shada from the user's real state) and `timeout -k 10 120`.
set -uo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

command -v nvim > /dev/null || {
    echo "MISSING: nvim on PATH"
    exit 1
}

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

# ---- the inits refuse -------------------------------------------------------------------------

vars=(XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME GIT_CONFIG_GLOBAL HALI_INSTALL_RESULT)

# try_init <init> <label> <expected text> VAR=value...: the init, with exactly these variables,
# must exit non-zero, say "refusing to run" and the expected text, and write nothing under $tmp.
try_init() {
    local init="$1" label="$2" expect="$3"
    shift 3
    local before after out status
    before="$(find "$tmp" -type f ! -name nvim.log | sort)"
    out="$(cd "$tmp" && env -i PATH="$PATH" HOME="$tmp/home" GIT_ALLOW_PROTOCOL=file "$@" \
        timeout 30 nvim --headless -i NONE -u "$root/$init" < /dev/null 2>&1)"
    status=$?
    after="$(find "$tmp" -type f ! -name nvim.log | sort)"
    [ "$status" -ne 0 ] || missing "$init ($label): exit status 0, it must refuse"
    grep -Fq "refusing to run" <<< "$out" || missing "$init ($label): no 'refusing to run' message (got: ${out:0:200})"
    grep -Fq -- "$expect" <<< "$out" || missing "$init ($label): the message does not name $expect (got: ${out:0:200})"
    [ "$before" = "$after" ] || missing "$init ($label): it wrote files (nvim.log aside): $(diff <(echo "$before") <(echo "$after") | head -5)"
}

for init in spec/install/lazy_init.lua spec/install/pack_init.lua; do
    [ -f "$init" ] || {
        missing "$init"
        continue
    }
    scratch="$tmp/hali-install-test.AAAA"
    other="$tmp/hali-install-test.BBBB"
    outside="$tmp/elsewhere"
    mkdir -p "$scratch/home" "$other" "$outside"
    full=(
        "XDG_CONFIG_HOME=$scratch/config" "XDG_DATA_HOME=$scratch/data" "XDG_STATE_HOME=$scratch/state"
        "XDG_CACHE_HOME=$scratch/cache" "GIT_CONFIG_GLOBAL=$scratch/gitconfig" "HALI_INSTALL_RESULT=$scratch/result"
    )
    for var in "${vars[@]}"; do
        args=()
        for entry in "${full[@]}"; do
            [ "${entry%%=*}" = "$var" ] || args+=("$entry")
        done
        try_init "$init" "$var unset" "$var" "${args[@]}"
        # The same variable pointing outside the scratch directory.
        args=()
        for entry in "${full[@]}"; do
            if [ "${entry%%=*}" = "$var" ]; then
                args+=("$var=$outside/x")
            else
                args+=("$entry")
            fi
        done
        try_init "$init" "$var outside the scratch dir" "$var" "${args[@]}"
    done
    # All under a scratch-named directory, but not ONE.
    args=("${full[@]}")
    args[1]="XDG_DATA_HOME=$other/data"
    try_init "$init" "two scratch dirs" "XDG_DATA_HOME" "${args[@]}"
    # Everything under one directory that is not named hali-install-test.*.
    try_init "$init" "no scratch name" "XDG_CONFIG_HOME" \
        "XDG_CONFIG_HOME=$outside/config" "XDG_DATA_HOME=$outside/data" "XDG_STATE_HOME=$outside/state" \
        "XDG_CACHE_HOME=$outside/cache" "GIT_CONFIG_GLOBAL=$outside/gitconfig" "HALI_INSTALL_RESULT=$outside/result"
done

# ---- the runner's nvim and timeout ------------------------------------------------------------

runner=scripts/lua-install-test.sh
[ -f "$runner" ] || missing "$runner"
grep -Eq 'timeout -k 10 120 ' "$runner" || missing "$runner: no 'timeout -k 10 120' (a Neovim that ignores TERM must be killed)"

# A fake nvim on PATH records its argv; the runner then reports the missing result, which is fine.
mkdir -p "$tmp/bin" "$tmp/lazy/lua/lazy"
: > "$tmp/lazy/lua/lazy/init.lua"
cat > "$tmp/bin/nvim" << 'FAKE'
#!/bin/sh
{ echo "--"; printf '%s\n' "$@"; } >> "$FAKE_NVIM_ARGV"
exit 0
FAKE
chmod +x "$tmp/bin/nvim"
: > "$tmp/argv"
env PATH="$tmp/bin:$PATH" FAKE_NVIM_ARGV="$tmp/argv" HALI_LAZY_DIR="$tmp/lazy" \
    "$runner" > "$tmp/runner.out" 2>&1 < /dev/null
calls="$(grep -c '^--$' "$tmp/argv")"
[ "$calls" -eq 2 ] || missing "$runner started nvim $calls time(s), not 2 (lazy.nvim, vim.pack)"
nones="$(grep -Fx -A1 -e '-i' "$tmp/argv" | grep -Fxc NONE)"
[ "$nones" -eq 2 ] || missing "$runner does not start nvim with '-i NONE' both times (found $nones)"

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: the inits refuse outside one hali-install-test.* directory, and the runner passes -i NONE"
