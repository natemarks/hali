#!/usr/bin/env bash
# #159: docs/agent-usage.md §10 says that a file the scan filters hide keeps a Resource from
# being pruned.
set -uo pipefail

doc=docs/agent-usage.md
# §10 joined into one line, then one sentence per line.
section=$(sed -n '/^## 10\. Scan roots/,/^## More/p' "$doc" | tr '\n' ' ' |
    sed 's/\([.;]\) /\1\n/g')

if ! grep -iE -- 'filter|max.size|media.type' <<<"$section" | grep -qiE 'prune'; then
    echo "$doc §10: no sentence says a file hidden by a filter (--max-size, --media-type) keeps a Missing Resource from being pruned"
    exit 1
fi
