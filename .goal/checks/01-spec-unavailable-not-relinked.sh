#!/usr/bin/env bash
# #164: spec §7 and §9.1 **Bare scan:** say an unavailable root's Resources are not relinked,
# and §9.1 says one whose content a new file has is ambiguous.
set -uo pipefail

spec=docs/spec.md
fail=0

# The backticks in the patterns are literal markdown.
# shellcheck disable=SC2016
# §7: the list item about a bare scan.
section7=$(sed -n '/^## 7\. Scan/,/^## 8\./p' "$spec" | grep -E '^ *- A bare `hali scan')
# shellcheck disable=SC2016
# §9.1: from **Bare scan:** to the next bold heading of that paragraph.
section9=$(grep -F '**Bare scan:**' "$spec" | sed 's/.*\*\*Bare scan:\*\*//; s/\*\*`--list`:\*\*.*//')

# A sentence that both negates and mentions relinking.
says_not_relinked() {
    printf '%s\n' "$1" | sed 's/\([.;]\) /\1\n/g' |
        grep -i 'relink' |
        grep -qiwE "never|not|nor|no|cannot"
}

if ! says_not_relinked "$section7"; then
    echo "$spec §7 (bare scan): does not say an unavailable root's Resources are not relinked"
    fail=1
fi
if ! says_not_relinked "$section9"; then
    echo "$spec §9.1 **Bare scan:**: does not say an unavailable root's Resources are not relinked"
    fail=1
fi
if ! grep -qi 'ambiguous' <<<"$section9"; then
    echo "$spec §9.1 **Bare scan:**: does not say such a Resource with a matching new file is ambiguous"
    fail=1
fi
exit "$fail"
