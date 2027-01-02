#!/usr/bin/env bash
# Goal map 6: docs/spec.md 9.1 states the error order of `add` (#77).
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

section="$(awk '
    /^### 9\.1 / { on = 1; next }
    on && /^### / { exit }
    on { print }
' docs/spec.md)"

# The paragraph is one line, like its neighbours in 9.1.
# shellcheck disable=SC2016 # literal backticks
para="$(grep -F -- '`add` error order' <<< "$section")"
if [ -z "$para" ]; then
    echo "MISSING: docs/spec.md 9.1: no \"\`add\` error order\" paragraph"
    exit 1
fi

failed=0
for text in "No file is opened or hashed" "--agent" "--title" UNKNOWN_TYPE UNKNOWN_CONCEPT \
    NON_UTF8_PATH NOT_A_REGULAR_FILE FILE_UNREADABLE POSSIBLE_MOVE SHACL_VIOLATION; do
    if ! grep -Fq -- "$text" <<< "$para"; then
        echo "MISSING: docs/spec.md 9.1 \`add\` error order: no \"$text\""
        failed=1
    fi
done
exit "$failed"
