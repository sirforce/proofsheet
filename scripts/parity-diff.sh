#!/bin/zsh
# Show the normalized diff for one failing fixture after running the parity tests.
#   scripts/parity-diff.sh features/alerts.md [heading-parity-report]
cd "${0:A:h}/.."
report=${2:-parity-report}
diff -u "build/$report/$1.expected.html" "build/$report/$1.actual.html"
