#!/bin/bash
# A new version number must rebuild the service bundle, whose Info.plist states it.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

# make exits non-zero under -q whenever something is stale, which the service always is.
RULES="$(make -pq all 2>/dev/null || true)"
grep -q '/Contents/MacOS/Shaw-Spell: .*current-version' <<< "$RULES" || {
    echo "FAILED: the service bundle does not depend on current-version" >&2
    exit 1
}
echo "✓ the service bundle follows current-version"
