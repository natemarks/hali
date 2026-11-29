#!/usr/bin/env bash
# Run the plugin specs headless with plenary-busted. Reads LUA_SPECS (default spec) from the
# environment; HALI_PLENARY_DIR / HALI_TELESCOPE_DIR are read by spec/minimal_init.lua.
# Temporary XDG dirs: the run never touches the developer's own Neovim state.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

specs="${LUA_SPECS:-spec}"
# The directory goes into a Vim command inside a Lua table: refuse anything that could break out.
case "$specs" in
*[\'\"\\{}\ ]* | *$'\n'*)
    echo "error: LUA_SPECS must not contain quotes, backslashes, braces, spaces or newlines" >&2
    exit 2
    ;;
esac
if ! command -v nvim > /dev/null; then
    echo "error: nvim (Neovim 0.12) is required for lua-test" >&2
    exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
export XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/data"
export XDG_STATE_HOME="$tmp/state" XDG_CACHE_HOME="$tmp/cache"
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"

# Plenary exits non-zero when a spec fails or errors; with no spec file it passes.
nvim --headless --noplugin -u spec/minimal_init.lua \
    -c "PlenaryBustedDirectory $specs {minimal_init='spec/minimal_init.lua', sequential=true, timeout=60000}"
