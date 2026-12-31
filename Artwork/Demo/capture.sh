#!/bin/bash
# Offline AppKit snapshots. Requires a logged-in macOS desktop.
set -euo pipefail
if [[ $# != 1 || "$1" != /* ]]; then
    echo "Usage: bash Artwork/Demo/capture.sh /absolute/output/directory" >&2
    exit 2
fi
cd "$(dirname "$0")/../.."
mkdir -p "$1"
out=$(cd "$1" && pwd -P)
work=$(mktemp -d "$out/.capture.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work/tmp"
mkdir "$TMPDIR" "$work/home"
ln -s "$PWD/docs" "$work/docs"

# Redact the home directory in a temporary copy of the preference model.
sources=()
for file in Sources/*.swift; do
    if [[ "$file" == Sources/TypingPreferences.swift ]]; then
        sed 's#private static let defaultFolder = .*#private static let defaultFolder = "~/Library/Application Support/KanaBopoA/Engine"#' \
            "$file" > "$work/TypingPreferences.swift"
        file="$work/TypingPreferences.swift"
    fi
    sources+=("$file")
done
xcrun swiftc -swift-version 5 -D TESTS -target arm64-apple-macosx27.0 \
    -module-cache-path "$work/cache" "${sources[@]}" Artwork/Demo/Capture/main.swift -o "$work/shot"
CFFIXED_USER_HOME="$work/home" "$work/shot" "$work"
mv -f "$work"/settings-*.png "$out/"
