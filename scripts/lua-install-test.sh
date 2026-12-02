#!/usr/bin/env bash
# Install smoke test of the Neovim plugin (dev and CI only; not in static): install hali.nvim
# through lazy.nvim (the pinned checkout from `scripts/lua-deps.sh lazy`, or HALI_LAZY_DIR) and
# through Neovim 0.12's vim.pack, with the README lines, from a scratch git repo of the working
# tree's plugin files that stands in for GitHub. spec/install/{lazy,pack}_init.lua assert :Hali,
# :checkhealth hali and :help hali, and write their result to HALI_INSTALL_RESULT.
#
# Offline: git may use the file protocol only, through a throwaway global config (no system or
# user config, no hooks, no signing). Every write goes to a temporary directory, removed on exit:
# the XDG dirs, HOME, the scratch repo, the installs and a copy of lazy.nvim (lazy.nvim writes its
# doc/tags into its own tree, so it runs from the copy). The checkouts are only read.
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root"

for tool in nvim git timeout; do
    if ! command -v "$tool" > /dev/null; then
        echo "error: $tool is required for lua-install-test" >&2
        exit 1
    fi
done

lazy_dir="${HALI_LAZY_DIR:-$root/.deps/lazy.nvim}"
if [ ! -f "$lazy_dir/lua/lazy/init.lua" ]; then
    echo "error: no lazy.nvim at $lazy_dir (run scripts/lua-deps.sh lazy, or set HALI_LAZY_DIR)" >&2
    exit 1
fi
lazy_dir="$(cd -P -- "$lazy_dir" && pwd -P)"
# A lazy.nvim at another commit than the pinned one still runs, with a warning.
if [ -n "${LAZY_REV:-}" ]; then
    lazy_head=""
    if [ -e "$lazy_dir/.git" ]; then
        lazy_head="$(git -C "$lazy_dir" rev-parse HEAD 2> /dev/null || true)"
    fi
    if [ "$lazy_head" != "$LAZY_REV" ]; then
        echo "WARN: lazy.nvim at $lazy_dir is at ${lazy_head:-an unknown commit}, not LAZY_REV $LAZY_REV" >&2
    fi
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/hali-install-test.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
tmp="$(cd -P -- "$tmp" && pwd -P)"
# The directory becomes a file:// URL in the git config: no character that needs quoting there.
if ! LC_ALL=C bash -c '[[ "$1" =~ ^/[A-Za-z0-9._/-]+$ ]]' _ "$tmp"; then
    echo "error: the temporary directory $tmp holds characters a file:// URL cannot take as is" >&2
    exit 1
fi

# lazy.nvim runs from a copy in the scratch tree, so nothing is written into the checkout.
cp -R -- "$lazy_dir" "$tmp/lazy.nvim"
lazy_dir="$tmp/lazy.nvim"

# ---- the plugin files of the working tree, tracked or untracked but not ignored ----------------

work="$tmp/work"
mkdir -p -- "$work"
while IFS= read -r -d '' file; do
    # A tracked file deleted from the working tree is not part of it.
    if [ -e "$file" ] || [ -L "$file" ]; then
        mkdir -p -- "$work/$(dirname -- "$file")"
        cp -P -- "$file" "$work/$file"
    fi
done < <(git ls-files -z -co --exclude-standard -- plugin lua doc lazy.lua)

# ---- git: no system or user config, the file protocol only, GitHub replaced by a directory -----

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
    GIT_COMMON_DIR GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT NVIM_APPNAME
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$tmp/gitconfig"
export GIT_ALLOW_PROTOCOL=file
export GIT_TERMINAL_PROMPT=0
export HOME="$tmp/home"
mkdir -p -- "$HOME"
: > "$GIT_CONFIG_GLOBAL"
git config --global user.name "hali install test"
git config --global user.email "install-test@invalid"
git config --global commit.gpgSign false
git config --global tag.gpgSign false
git config --global init.defaultBranch main
git config --global core.hooksPath /dev/null
git config --global "url.file://$tmp/github/.insteadOf" https://github.com/

git -C "$work" init --quiet
git -C "$work" add -A
git -C "$work" commit --quiet -m "hali.nvim, as the install test found it"
git -C "$work" tag -a v0.1.0 -m v0.1.0
mkdir -p -- "$tmp/github/natemarks"
git clone --quiet --bare -- "$work" "$tmp/github/natemarks/hali.git"

# ---- each plugin manager, in its own XDG dirs --------------------------------------------------

failed=0
# run <name> <init>: one headless Neovim, at most 120 s; its result file says ok or what failed.
run() {
    local name="$1" init="$2" dir="$tmp/$1" status=0
    mkdir -p -- "$dir/config" "$dir/data" "$dir/state" "$dir/cache"
    (
        cd -- "$tmp"
        export XDG_CONFIG_HOME="$dir/config" XDG_DATA_HOME="$dir/data"
        export XDG_STATE_HOME="$dir/state" XDG_CACHE_HOME="$dir/cache"
        export HALI_INSTALL_RESULT="$dir/result" HALI_LAZY_DIR="$lazy_dir"
        timeout -k 10 120 nvim --headless -i NONE -u "$init" < /dev/null
    ) || status=$?
    # The result is read as text: a NUL byte becomes a line break, so nothing in it is hidden.
    if [ -f "$dir/result" ] && [ "$(tr '\0' '\n' < "$dir/result" | head -n 1)" = ok ] && [ "$status" -eq 0 ]; then
        printf '\nlua-install-test: %s OK\n' "$name"
        return
    fi
    failed=1
    printf '\n'
    if [ -f "$dir/result" ]; then
        tr '\0' '\n' < "$dir/result" | grep -av '^ok$' || true
    fi
    if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then
        echo "fail: $name: Neovim did not finish within 120 s"
    elif [ "$status" -ne 0 ]; then
        echo "fail: $name: Neovim exited $status"
    elif [ ! -f "$dir/result" ]; then
        echo "fail: $name: the init wrote no result"
    fi
    printf 'lua-install-test: %s FAILED\n' "$name"
}

run lazy.nvim "$root/spec/install/lazy_init.lua"
run vim.pack "$root/spec/install/pack_init.lua"
exit "$failed"
