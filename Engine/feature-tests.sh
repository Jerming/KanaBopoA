#!/bin/bash
# Local checks with no visible windows, account, production preferences or IMK registration.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d "${TMPDIR:-/tmp}/guBopomofo-check.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
compile() {
  xcrun swiftc -swift-version 5 -target arm64-apple-macosx27.0 -module-cache-path "$out/Cache" "$@"
}
compile -O Sources/LayoutDetector.swift Sources/LayoutWeights.swift Tests/LayoutDetector/main.swift -o "$out/Detector"
"$out/Detector"
compile Sources/RomajiDetector.swift Tests/RomajiDetector/main.swift -o "$out/Romaji"
"$out/Romaji"
compile Engine/TypoHighlight.swift Engine/Tests/TypoHighlightTests.swift -o "$out/Highlight"
"$out/Highlight"
# The app stays inactive. A local NSTextView exercises the production
# compare-before-write and undo logic, including stale focus and selections.
compile -D TESTS Sources/*.swift Tests/LayoutRecovery/main.swift -o "$out/Recovery"
"$out/Recovery"
