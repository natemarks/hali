#!/usr/bin/env bash
# Row 9 (#152): spec §6 and §9.1 say a file in the data or state dir is never a Resource.
set -euo pipefail
cd "$(dirname "$0")/../.."

spec=docs/spec.md
rule="file inside hali's data dir or state dir"
fail=0

# The lines from the heading matching $1 up to the next "## " or "### " heading.
section() {
    awk -v start="$1" '/^##+ / { on = ($0 ~ start) } on' "$spec"
}

# need <label> <text> <phrase>: the line stating the rule also holds <phrase>.
need() {
    if ! grep -F -- "$rule" <<<"$2" | grep -qF -- "$3"; then
        echo "$spec $1: no line with \"$rule\" that also says \"$3\""
        fail=1
    fi
}

six="$(section '^## 6[.] ' | grep -F '**What can be a Resource:**' || true)"
need "§6 What can be a Resource" "$six" "never a Resource"
need "§6 What can be a Resource" "$six" "real path"
need "§6 What can be a Resource" "$six" "usage error"

nine="$(section '^### 9[.]1 ')"
need "§9.1" "$nine" "usage error"
# shellcheck disable=SC2016 # literal backticks
need "§9.1" "$nine" '`add`'
# shellcheck disable=SC2016 # literal backticks
need "§9.1" "$nine" '`relink <ref> <path>`'

exit "$fail"
