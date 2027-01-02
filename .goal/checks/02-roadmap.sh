#!/usr/bin/env bash
# Goal map 7: ROADMAP.md drops #77 and updates its date and open-issue count.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

failed=0
if grep -Eq '#77([^0-9]|$)' ROADMAP.md; then
    echo "MISSING: ROADMAP.md still lists #77"
    failed=1
fi
if ! grep -Fq "Last updated: 2027-01-02, against 136 open issues" ROADMAP.md; then
    echo "MISSING: ROADMAP.md: no \"Last updated: 2027-01-02, against 136 open issues\""
    failed=1
fi
exit "$failed"
