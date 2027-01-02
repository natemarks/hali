#!/usr/bin/env bash
# Goal map 7: ROADMAP.md no longer lists #239 and its date and count are updated.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
if grep -Eq '#239([^0-9]|$)' ROADMAP.md; then
    echo "MISSING removal: ROADMAP.md still mentions #239:"
    grep -En '#239([^0-9]|$)' ROADMAP.md | cut -c1-120
    failed=1
fi
grep -Eq '^Last updated: 2027-01-02, against 134 open issues\.' ROADMAP.md || {
    echo "MISSING in ROADMAP.md: 'Last updated: 2027-01-02, against 134 open issues.'"
    failed=1
}
exit "$failed"
