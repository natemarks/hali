#!/usr/bin/env bash
set -uo pipefail

# #163: the spec says that a bare scan treats an empty root with cataloged Resources as
# unavailable, in §7 and in §9.1 **Bare scan:**.

cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
spec=docs/spec.md

section7="$(awk '/^## 7\. /{on=1; next} /^## /{on=0} on' "$spec")"
bare="$(awk 'index($0, "**Bare scan:**") { sub(/.*\*\*Bare scan:\*\*/, ""); sub(/\*\*`--list`:\*\*.*/, ""); print }' "$spec")"

says='empty[^.]{0,200}cataloged|cataloged[^.]{0,200}[^a-z]empty'
status=0
if ! grep -Eqi "$says" <<<"$section7"; then
    echo "$spec §7: does not say that a bare scan treats an empty root with cataloged Resources as unavailable"
    status=1
fi
if ! grep -Eqi "$says" <<<"$bare"; then
    echo "$spec §9.1 **Bare scan:**: does not say that an empty root with cataloged Resources is unavailable"
    status=1
fi
exit "$status"
