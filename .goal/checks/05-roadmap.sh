#!/usr/bin/env bash
# Row 5: ROADMAP.md drops #78 and counts one issue fewer.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

status=0
if grep -qE '#78([^0-9]|$)' ROADMAP.md; then
    echo "ROADMAP.md still lists #78" >&2
    status=1
fi
if ! grep -qF 'Last updated: 2027-01-02, against 135 open issues' ROADMAP.md; then
    echo "ROADMAP.md does not say: Last updated: 2027-01-02, against 135 open issues" >&2
    status=1
fi
exit "$status"
