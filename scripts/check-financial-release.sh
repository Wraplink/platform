#!/usr/bin/env bash
# Backend's original immutable manifest ends at 149. Verify the reviewed extension too.
set -euo pipefail
export LC_ALL=C
extra=$(realpath "$(dirname "$0")/financial-150.sha256")
cd "${1:?Backend checkout required}"
# Each manifest pins the entire history. The first release needed a separate
# supplement. Never combine it with the newer, already complete manifests.
files=(scripts/edge-release.sha256)
case $(sha256sum scripts/edge-release.sha256 | cut -d' ' -f1) in
  690416a51f6880d07fffb09b2da6a36439540ef8f56a6275db9d1345d2495646)
    [[ $(sha256sum "$extra" | cut -d' ' -f1) == c7f1363c70a3e50b285912efd56683890ce98c079d1094d03269b2e296d44490 ]]
    files+=("$extra")
    target=150 ;;
  6b64c37e00a43d52813e3c91031105be5ed9f260342d351e3e178ee9bb4a5300) target=150 ;;
  146b97cc340c5c4d468c351199ded13ea38de4f56602936c26c15e03f1ec2e91) target=151 ;;
  1282b84eabc86c2d667cf87f77dbee302812ab9d7cff144032b4e0cabf0aac97) target=152 ;;
  *) echo 'Unreviewed Backend migration manifest' >&2; exit 1 ;;
esac
diff -u <(awk '{print $2}' "${files[@]}" | sort) <(printf '%s\n' migrations/* | sort)
sha256sum --strict --quiet -c "${files[@]}"
echo "Verified $(printf '%s\n' migrations/*.sql | wc -l) SQL files through $target"
