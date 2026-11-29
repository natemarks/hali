#!/usr/bin/env bash
# Goal map 9: docs/spec.md matches the plugin. §12 lists the lua/hali/ modules that exist, §10.3's
# preview sentence names the bounded read and no longer names Telescope's file previewer, and
# §10.4 Calls names the `show` call. Also the `:Hali info` float in §10.3 and the README commands.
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

# Goal map 20 (§10.3): the `:Hali info` float is documented: its close keys, the rounded border
# titled with the title, the 50-relation cap, the loading and unavailable states, the timeout.
section="$(awk '/^### 10\.3 /{ on = 1; next } on && /^(#|---)/ { exit } on { print }' "$spec")"
grep -Fq "\`q\`" <<< "$section" || missing "$spec §10.3: name the \`q\` key that closes the :Hali info float"
grep -Fq '<Esc>' <<< "$section" || missing "$spec §10.3: name the <Esc> key that closes the :Hali info float"
grep -Eiq 'rounded border' <<< "$section" || missing "$spec §10.3: say the float has a rounded border (titled with the title)"
grep -Eq '(^|[^0-9])50([^0-9]|$)' <<< "$section" || missing "$spec §10.3: say the card lists at most 50 relations"
grep -Fq 'loading…' <<< "$section" || missing "$spec §10.3: describe the \`loading…\` state"
grep -Fq 'unavailable' <<< "$section" || missing "$spec §10.3: describe the \`unavailable\` state"
grep -Fq '15 s' <<< "$section" || missing "$spec §10.3: say that \`show\` times out after 15 s"

# Goal map 19: the README names only commands that exist, and mentions the preview and the card.
readme=README.md
nvim_line="$(grep -E '^In Neovim:' "$readme" | head -n 1)"
[ -n "$nvim_line" ] || missing "$readme: no 'In Neovim:' line"
for command in ':Hali find' ':Hali info'; do
    grep -Fq "$command" <<< "$nvim_line" || missing "$readme: the In Neovim line does not name $command"
done
for command in ':Hali concepts' ':Hali types' ':Hali related'; do
    ! grep -Fq "$command" "$readme" || missing "$readme names $command, which does not exist yet"
done
grep -Eiq 'preview' "$readme" || missing "$readme: mention the preview"
grep -Eiq 'metadata card|info card|\bcard\b' "$readme" || missing "$readme: mention the metadata card"

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo "ok: the docs match the plugin"
