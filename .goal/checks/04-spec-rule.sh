#!/usr/bin/env bash
# Row 4: spec §9.5 text mode states the rule.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

# shellcheck disable=SC2016 # literal Markdown backticks
rule='`unchanged` whenever `changes` is empty, dry run or not'
# shellcheck disable=SC2016
text_mode=$(grep -F -- '- **Text mode:** `concept add`' docs/spec.md || true)
if [[ $text_mode != *"$rule"* ]]; then
    echo "docs/spec.md §9.5 text mode does not say: $rule" >&2
    exit 1
fi
