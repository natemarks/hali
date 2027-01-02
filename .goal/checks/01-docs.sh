#!/usr/bin/env bash
# Spec §4.1 says unknown keys are warned about; agent-usage §5 says a warning is informational.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1

status=0

spec=$(awk '/^### 4\.1 /{on=1; print; next} /^##/ && !/^```/{on=0} on' docs/spec.md)
if ! grep -qi 'unknown key' <<<"$spec"; then
    echo "docs/spec.md §4.1 does not say what happens to an unknown key"
    status=1
fi

usage=$(awk '/^## 5\. /{on=1; print; next} /^## /{on=0} on' docs/agent-usage.md)
if ! grep -q 'warning:' <<<"$usage"; then
    echo "docs/agent-usage.md §5 does not mention a \`warning:\` line on stderr"
    status=1
fi

exit "$status"
