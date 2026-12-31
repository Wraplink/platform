#!/usr/bin/env bash
# Backend's original immutable manifest ends at 149. Verify the reviewed extension too.
set -euo pipefail
export LC_ALL=C
extra=$(realpath "$(dirname "$0")/financial-150.sha256")
cd "${1:?Backend checkout required}"
[[ $(sha256sum scripts/edge-release.sha256 | cut -d' ' -f1) == 690416a51f6880d07fffb09b2da6a36439540ef8f56a6275db9d1345d2495646 ]]
[[ $(sha256sum "$extra" | cut -d' ' -f1) == c7f1363c70a3e50b285912efd56683890ce98c079d1094d03269b2e296d44490 ]]
diff -u <(awk '{print $2}' scripts/edge-release.sha256 "$extra" | sort) <(printf '%s\n' migrations/* | sort)
sha256sum --strict --quiet -c scripts/edge-release.sha256
sha256sum --strict --quiet -c "$extra"
echo 'Verified 209 SQL files through 150'
