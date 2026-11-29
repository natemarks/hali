#!/usr/bin/env bash
# Run the plugin specs headless with plenary-busted. Reads LUA_SPECS (default spec) from the
# environment; HALI_PLENARY_DIR / HALI_TELESCOPE_DIR are read by spec/minimal_init.lua.
# Temporary XDG dirs: the run never touches the developer's own Neovim state.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

specs="${LUA_SPECS:-spec}"
# An allow-list, then an existing directory. The value then reaches Neovim only as data (an
# environment variable read by Lua), never inside a Vim or Lua command string.
if ! [[ "$specs" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    echo "error: LUA_SPECS must be a directory named with A-Z a-z 0-9 . _ / - only" >&2
    exit 2
fi
if [ ! -d "$specs" ]; then
    echo "error: LUA_SPECS: $specs is not a directory" >&2
    exit 2
fi
# plenary hands the directory to find(1) as an argument: never let it read as an option.
case "$specs" in
-*) specs="./$specs" ;;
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

# Plenary exits 1 when a spec fails, errors or times out, 0 otherwise (also with no spec file).
LUA_SPECS="$specs" nvim --headless --noplugin -u spec/minimal_init.lua \
    -c "lua require('plenary.test_harness').test_directory(vim.env.LUA_SPECS, {minimal_init='spec/minimal_init.lua', sequential=true, timeout=60000})"
