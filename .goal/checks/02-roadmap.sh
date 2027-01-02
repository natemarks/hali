#!/usr/bin/env bash
# ROADMAP.md drops #190 and shows v0.2.1 as released, with no 0.2.1 milestone.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1

status=0

if grep -nE '#190([^0-9]|$)' ROADMAP.md; then
    echo "ROADMAP.md still lists #190"
    status=1
fi
if ! grep -q 'v0\.2\.1 is released' ROADMAP.md; then
    echo "ROADMAP.md does not say \"v0.2.1 is released\""
    status=1
fi
if grep -nF '**0.2.1**' ROADMAP.md; then
    echo "ROADMAP.md still has a 0.2.1 milestone"
    status=1
fi

exit "$status"
