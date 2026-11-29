#!/usr/bin/env bash
# Goal map 9: docs/spec.md matches the plugin. §12 lists the lua/hali/ modules that exist, §10.3's
# preview sentence names the bounded read and no longer names Telescope's file previewer, and
# §10.4 Calls names the `show` call.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
missing() {
    echo "MISSING: $*"
    failed=1
}

spec=docs/spec.md

# §12: the lua/hali/ layout line.
layout="$(grep -E '^[│├└ ─]*lua/hali/' "$spec" | head -n 1)"
if [ -z "$layout" ]; then
    missing "$spec §12: no 'lua/hali/' layout line"
else
    comment="${layout#*#}"
    for module in init config cli entry open pickers card preview info text; do
        grep -Eq "(^|[^a-z_])${module}([^a-z_]|$)" <<< "$comment" ||
            missing "$spec §12: the lua/hali/ line does not list '${module}': $layout"
    done
    grep -Fq 'health planned (#32)' <<< "$layout" ||
        missing "$spec §12: the lua/hali/ line must say 'health planned (#32)': $layout"
    grep -Fq '#30' <<< "$layout" &&
        missing "$spec §12: the lua/hali/ line still plans #30 work: $layout"
fi

# §10.3 Previews and actions: from its heading to the next heading or rule.
section="$(awk '/^### 10\.3 /{ on = 1; next } on && /^(#|---)/ { exit } on { print }' "$spec")"
[ -n "$section" ] || missing "$spec has no §10.3 section"
preview="$(grep -E '^- \*\*Preview' <<< "$section" | head -n 1)"
[ -n "$preview" ] || missing "$spec §10.3: no '**Preview:**' bullet"
if grep -Fq "file previewer" <<< "$preview"; then
    missing "$spec §10.3: the preview sentence still names Telescope's file previewer: $preview"
fi
grep -Fq '256 KiB' <<< "$section" ||
    missing "$spec §10.3: say that the preview reads at most 256 KiB"
grep -Eiq 'binary' <<< "$section" ||
    missing "$spec §10.3: say that binary content gets the metadata card"

# §10.4 Integration: the Calls bullet.
section="$(awk '/^### 10\.4 /{ on = 1; next } on && /^(#|---)/ { exit } on { print }' "$spec")"
grep -Fq 'hali show --json -- <id or path>' <<< "$section" ||
    missing "$spec §10.4 Calls: name 'hali show --json -- <id or path>'"
grep -Fq 'hali find --json --limit' <<< "$section" ||
    missing "$spec §10.4 Calls lost its 'hali find --json --limit' sentence"

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: the docs match the plugin"
