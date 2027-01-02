#!/usr/bin/env bash
# Goal map 2: AGENTS.md agrees with spec 9.3 and the old "any shape change bumps" sentence is gone.
# shellcheck disable=SC2016 # backticks in the phrases are literal
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

line='- **The JSON output is a contract** for Neovim and agents (spec §9.3). Adding a key keeps `schema_version`; removing or changing one bumps it. Either way, update `hali schema` and the snapshots that the plugin tests consume.'

failed=0
grep -Fxq -- "$line" AGENTS.md || {
    echo "MISSING line in AGENTS.md: $line"
    failed=1
}
if grep -Fq 'Changing its shape means bumping' AGENTS.md; then
    echo "MISSING removal: AGENTS.md still says 'Changing its shape means bumping'"
    failed=1
fi
exit "$failed"
