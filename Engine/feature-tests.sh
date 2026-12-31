#!/bin/bash
# Local checks with no visible windows, account, production preferences or IMK registration.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d "${TMPDIR:-/tmp}/guBopomofo-check.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
xcrun swiftc -swift-version 5 -target arm64-apple-macosx27.0 -module-cache-path "$out/Cache" \
  Engine/TypoHighlight.swift Engine/Tests/TypoHighlightTests.swift -o "$out/Highlight"
"$out/Highlight"

# Native Swift-only checks never invoke live inference or the user's spell checker.
xcrun swiftc -swift-version 5 -target arm64-apple-macosx27.0 -module-cache-path "$out/Cache" \
  Engine/LocalAdvisor.swift Engine/Tests/LocalAdvisorTests.swift -o "$out/Advice"
"$out/Advice"
xcrun swiftc -swift-version 5 -target arm64-apple-macosx27.0 -module-cache-path "$out/Cache" \
  Engine/LocalAdvisor.swift Engine/Composition.swift Engine/Tests/CompositionTests.swift -o "$out/Composition"
"$out/Composition"
