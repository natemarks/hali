#!/usr/bin/env bash
# #98: spec §2.7 and the `unrelate` and `forget` bullets of §9 say both proceed when the change
# adds no SHACL violation that was not there before.
set -uo pipefail

spec=docs/spec.md
fail=0

# The backticks in the patterns are literal markdown.
# shellcheck disable=SC2016
section2=$(sed -n '/^### 2\.7 /,/^### 2\.8 /p' "$spec")
# shellcheck disable=SC2016
unrelate=$(grep -E '^- \*\*`unrelate <A> <R> <B>`:\*\*' "$spec")
# shellcheck disable=SC2016
forget=$(grep -E '^- \*\*`forget <ref> \[--force\]`:\*\*' "$spec")

# Speaks of violations that are new, added or were not there before.
says_no_new_violation() {
    grep -i 'violation' <<<"$1" |
        grep -qiE 'no new|new (SHACL )?violation|adds? no|not (already )?there before'
}

if grep -qF 'every later mutation until it is removed' <<<"$section2"; then
    echo "$spec §2.7: still says every later mutation fails until a dangling relation is removed"
    fail=1
fi
# shellcheck disable=SC2016
if ! { says_no_new_violation "$section2" && grep -qF '`unrelate`' <<<"$section2" &&
    grep -qF '`forget`' <<<"$section2"; }; then
    echo "$spec §2.7: does not say \`unrelate\` and \`forget\` proceed when they add no new violation"
    fail=1
fi
if ! says_no_new_violation "$unrelate"; then
    echo "$spec §9 \`unrelate\` bullet: does not say it proceeds when it adds no new violation"
    fail=1
fi
if ! says_no_new_violation "$forget"; then
    echo "$spec §9 \`forget\` bullet: does not say it proceeds when it adds no new violation"
    fail=1
fi
exit "$fail"
