#!/usr/bin/env bash
# Goal map 4: docs/agent-usage.md and skill/SKILL.md tell agents to ignore unknown keys and when
# the version changes; SKILL.md stays under 200 lines.
# shellcheck disable=SC2016 # backticks in the phrases are literal
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
for file in docs/agent-usage.md skill/SKILL.md; do
    text="$(tr '\n' ' ' < "$file" | sed 's/\*\*//g' | tr -s ' ')"
    for phrase in 'Ignore unknown keys' \
        'Adding a key keeps `schema_version`; removing or changing one bumps it'; do
        grep -Fq -- "$phrase" <<< "$text" || {
            echo "MISSING in $file: $phrase"
            failed=1
        }
    done
done
lines="$(wc -l < skill/SKILL.md)"
if [ "$lines" -ge 200 ]; then
    echo "MISSING: skill/SKILL.md under 200 lines (has $lines)"
    failed=1
fi
exit "$failed"
