#!/bin/zsh
# Promote reviewed renders from build/snapshots/ to the baselines in Tests/Snapshots/.
#   scripts/accept-snapshots.sh                 # all
#   scripts/accept-snapshots.sh mermaid-pie     # names matching a prefix
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p Tests/Snapshots
pattern=${1:-}
count=0
for f in build/snapshots/${pattern}*.png(N); do
  cp "$f" Tests/Snapshots/
  count=$((count + 1))
done
echo "Accepted $count snapshot(s) into Tests/Snapshots/"
