#!/usr/bin/env bash
# Goal map 5e: CI has a lua-test job on Neovim 0.12.3 (a setup action pinned by 40-hex SHA), the
# static-check job installs stylua 2.6.0, every `uses:` is pinned, the workflow token is
# read-only, and nothing in the workflow takes secrets or a cache.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

wf=.github/workflows/static-check.yml
[ -f "$wf" ] || {
    echo "MISSING: $wf"
    exit 1
}

# The text of one job: from `  <name>:` to the next two-space key.
job() {
    awk -v name="$1" '
        $0 ~ "^  " name ":[[:space:]]*$" { on = 1; print; next }
        on && /^  [A-Za-z0-9_-]+:/ { on = 0 }
        on { print }
    ' "$wf"
}

# Every action in every workflow is pinned to a full commit SHA.
unpinned="$(grep -hE '^[[:space:]]*-?[[:space:]]*uses:' .github/workflows/*.yml |
    grep -vE 'uses:[[:space:]]*[^@[:space:]]+@[0-9a-f]{40}([[:space:]]|$)' || true)"
[ -z "$unpinned" ] || missing "actions not pinned to a 40-hex SHA:
$unpinned"

# Least privilege, set for the whole workflow.
awk '/^permissions:/ { on = 1; next } on && /^[[:space:]]+contents:[[:space:]]*read[[:space:]]*$/ { found = 1 } on && /^[^[:space:]]/ { on = 0 } END { exit !found }' "$wf" ||
    missing "$wf: top-level 'permissions:' with 'contents: read'"

# Nothing risky.
grep -Eq 'pull_request_target|secrets\.|actions/cache|cache:' "$wf" &&
    missing "$wf uses pull_request_target, secrets or a cache"

lua="$(job lua-test)"
if [ -z "$lua" ]; then
    missing "$wf: a 'lua-test' job"
else
    grep -Eq 'actions/checkout@[0-9a-f]{40}' <<< "$lua" || missing "lua-test: pinned actions/checkout"
    grep -Eq 'uses:[[:space:]]*[^[:space:]]*(vim|nvim|neovim)[^[:space:]]*@[0-9a-f]{40}' <<< "$lua" ||
        missing "lua-test: a Neovim setup action (its name contains vim/nvim/neovim) pinned by 40-hex SHA"
    grep -Eq '0\.12\.3' <<< "$lua" || missing "lua-test: Neovim version 0.12.3"
    grep -Eq 'run:[[:space:]]*make lua-test[[:space:]]*$' <<< "$lua" || missing "lua-test: a step 'run: make lua-test'"
fi

static="$(job static-check)"
grep -Fq 'cargo install stylua --locked --version 2.6.0' <<< "$static" ||
    missing "static-check job: 'cargo install stylua --locked --version 2.6.0'"


# security A4: every checkout step sets `persist-credentials: false`.
checkouts="$(grep -cE '^[[:space:]]*-?[[:space:]]*uses:[[:space:]]*actions/checkout@' "$wf" || true)"
[ "${checkouts:-0}" -gt 0 ] || missing "$wf: no actions/checkout step found"
unsafe="$(awk '
    function flush() { if (inco && !ok) bad++; inco = 0; ok = 0 }
    /^[[:space:]]*-[[:space:]]/ { flush() }
    /^[[:space:]]*-?[[:space:]]*uses:[[:space:]]*actions\/checkout@/ { inco = 1 }
    inco && /^[[:space:]]+persist-credentials:[[:space:]]*false[[:space:]]*(#.*)?$/ { ok = 1 }
    END { flush(); print bad + 0 }
' "$wf")"
[ "$unsafe" = 0 ] ||
    missing "$wf: $unsafe actions/checkout step(s) without 'persist-credentials: false' in their 'with:'"

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: CI runs lua-test on Neovim 0.12.3 and installs stylua 2.6.0, all pinned"
