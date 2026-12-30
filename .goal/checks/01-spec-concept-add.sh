#!/usr/bin/env bash
set -euo pipefail

# #74 criterion 7: spec §9.1 (**Concepts:**) has a bullet that describes `concept add`.

spec="$(git rev-parse --show-toplevel)/docs/spec.md"
# shellcheck disable=SC2016 # the backticks are markdown, not a command substitution
start='- **`concept add <label> [--broader C]… [--alt L]…`**'

section="$(awk '/^\*\*Concepts:\*\*/ { on = 1; print; next } on && /^(\*\*|#)/ { on = 0 } on' "$spec")"
bullet="$(grep -F -- "$start" <<< "$section" || true)"

if [ -z "$bullet" ]; then
    echo "docs/spec.md §9.1 **Concepts:** has no bullet starting: $start"
    exit 1
fi

missing=0
for term in 'skos:altLabel' 'configured language' 'no-op' 'slug' 'alt_labels' 'LABEL_TAKEN'; do
    if ! grep -qF -- "$term" <<< "$bullet"; then
        echo "docs/spec.md: the concept add bullet does not mention: $term"
        missing=1
    fi
done
exit "$missing"
