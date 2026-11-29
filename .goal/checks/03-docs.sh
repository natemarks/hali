#!/usr/bin/env bash
# Goal map 11: docs/spec.md and the README match the plugin. §10.1 states the tree rules and the
# related display, §10.4 Calls names the describe call and the two find tokens, §12 lists the new
# lua/hali/ modules, and the README names the three new commands.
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
    for module in init config cli entry open pickers card preview info text tree vocab related; do
        grep -Eq "(^|[^a-z_])${module}([^a-z_]|$)" <<< "$comment" ||
            missing "$spec §12: the lua/hali/ line does not list '${module}': $layout"
    done
    grep -Fq 'health planned (#32)' <<< "$layout" ||
        missing "$spec §12: the lua/hali/ line must say 'health planned (#32)': $layout"
fi

# §10.1 Pickers: from its heading to the next heading or rule.
section="$(awk '/^### 10\.1 /{ on = 1; next } on && /^(#|---)/ { exit } on { print }' "$spec")"
[ -n "$section" ] || missing "$spec has no §10.1 section"
grep -Fq 'under each broader Concept' <<< "$section" ||
    missing "$spec §10.1: say that a Concept appears 'under each broader Concept'"
grep -Eiq 'cycle' <<< "$section" ||
    missing "$spec §10.1: say what a cycle does to the tree"
grep -Fq '10,000' <<< "$section" ||
    missing "$spec §10.1: say that the tree is cut at 10,000 rows"
grep -Fq "\`->\`" <<< "$section" ||
    missing "$spec §10.1: show an outgoing related entry with \`->\`"
grep -Fq "\`<-\`" <<< "$section" ||
    missing "$spec §10.1: show an incoming related entry with \`<-\`"
grep -Eiq 'relation id' <<< "$section" ||
    missing "$spec §10.1: say that a related entry shows the relation id"

# §10.4 Integration: the Calls bullet.
section="$(awk '/^### 10\.4 /{ on = 1; next } on && /^(#|---)/ { exit } on { print }' "$spec")"
grep -Fq 'hali describe --json' <<< "$section" ||
    missing "$spec §10.4 Calls: name 'hali describe --json'"
grep -Fq -e '--tag=<Concept id>' <<< "$section" ||
    missing "$spec §10.4 Calls: name '--tag=<Concept id>'"
grep -Fq -e '--type=<Type id>' <<< "$section" ||
    missing "$spec §10.4 Calls: name '--type=<Type id>'"
grep -Fq 'hali show --json -- <id or path>' <<< "$section" ||
    missing "$spec §10.4 Calls lost its 'hali show --json -- <id or path>' sentence"
grep -Fq 'hali find --json --limit' <<< "$section" ||
    missing "$spec §10.4 Calls lost its 'hali find --json --limit' sentence"

# The README names every command of the plugin.
readme=README.md
nvim_line="$(grep -E '^In Neovim:' "$readme" | head -n 1)"
[ -n "$nvim_line" ] || missing "$readme: no 'In Neovim:' line"
for command in ':Hali find' ':Hali info' ':Hali concepts' ':Hali types' ':Hali related'; do
    grep -Fq "$command" <<< "$nvim_line" || missing "$readme: the In Neovim line does not name $command"
done

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: the docs match the plugin"
