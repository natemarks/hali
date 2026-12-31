#!/usr/bin/env bash
# #159: spec §7 and §9.1 **Scan:** say a file the filters hide still keeps a Missing Resource
# with its content from being pruned.
set -uo pipefail

spec=docs/spec.md
fail=0

# §7: the list item about what the filters gate.
section7=$(sed -n '/^## 7\. Scan/,/^## 8\./p' "$spec" | grep -F '**Filters gate only new registrations:**')
# §9.1: the **Scan:** paragraph, cut at its own headings.
scan=$(grep '^\*\*Scan:\*\*' "$spec")
new_files=$(sed 's/.*\*\*New files\*\*//; s/\*\*Cataloged Resources under the root\*\*.*//' <<<"$scan")
moves=$(sed 's/.*\*\*Moves:\*\*//; s/\*\*Prune:\*\*.*//' <<<"$scan")

# need <text> <where> <phrase>
need() {
    if ! grep -qF -- "$3" <<<"$1"; then
        echo "$spec $2: missing \"$3\""
        fail=1
    fi
}

need "$section7" '§7 (filters)' 'still keeps a Missing Resource with its content from being pruned'
need "$new_files" '§9.1 **New files**' 'unless a Missing Resource has its byte size'
need "$moves" '§9.1 **Moves:**' 'is never a move candidate, but it still protects'
need "$moves" '§9.1 **Moves:**' 'with those files as its candidates'
need "$moves" '§9.1 **Moves:**' 'opened at most once'
need "$moves" '§9.1 **Moves:**' 'is no match and is not reported'
if grep -qF 'never opened' <<<"$new_files"; then
    echo "$spec §9.1 **New files**: still says a filtered file is never opened"
    fail=1
fi
exit "$fail"
