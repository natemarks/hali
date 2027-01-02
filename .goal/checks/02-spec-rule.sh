#!/usr/bin/env bash
# Goal map 1: docs/spec.md 9.3 states when schema_version changes. The phrases are matched in the
# section with line breaks and ** removed; they are recorded in .goal/plan.md.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

section="$(awk '/^### 9\.3 /{f=1; next} /^##/{f=0} f' docs/spec.md | tr '\n' ' ' | sed 's/\*\*//g' | tr -s ' ')"

failed=0
while IFS= read -r phrase; do
    grep -Fq -- "$phrase" <<< "$section" || {
        echo "MISSING in docs/spec.md 9.3: $phrase"
        failed=1
    }
done <<'PHRASES'
No bump: a new key anywhere in a `--json` payload or error envelope, a new command, a new error `rule`, a new `reason` in an error's `details`.
Bump: a key removed or renamed; its JSON type changed (including becoming nullable); an always-present key may now be absent; a value's meaning or unit changes; a new enum value in a success payload.
Consumers ignore unknown keys and handle an unknown `rule` through `message` and `suggested_command`.
`hali schema` describes exactly the running binary's output
validate against the same binary's schema
Schemas stay closed.
`hali query` results are outside this rule.
PHRASES
exit "$failed"
