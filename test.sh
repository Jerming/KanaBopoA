#!/bin/sh
set -eu

project=$(CDPATH= cd "$(dirname "$0")" && pwd -P)
build=$(mktemp -d "${TMPDIR:-/tmp}/KanaBopoA.tests.XXXXXXXX")
trap 'rm -rf "$build"' EXIT

"$project/Engine/feature-tests.sh"

# The engine uses a fake input backend and reads a disposable preference file.
# The shortcut suite does not register or send any keys.
(
    cd "$build"
    run_suite() {
        xcrun swiftc -swift-version 5 -target arm64-apple-macosx27.0 -module-cache-path "$PWD/swift-cache" \
            "$project/Sources/$2.swift" "$project/Tests/$1/main.swift" -o "$1"
        TMPDIR="$PWD/" "./$1"
    }
    run_suite Engine InputEngine
    run_suite Shortcut GlobalShortcut
    run_suite ReleaseFeed ReleaseFeed
    run_suite CaretPosition CaretPositionChannel
)

# This test only touches a uniquely named temporary preference domain.
xcrun swiftc -swift-version 5 -target arm64-apple-macosx27.0 -module-cache-path "$build/swift-cache" \
  "$project/Sources/InputEngine.swift" "$project/Tests/Sync/Sync.swift" -o "$build/Sync"
"$build/Sync"

xcrun swiftc -swift-version 5 -target arm64-apple-macosx27.0 -module-cache-path "$build/swift-cache" \
  "$project/Sources/InputEngine.swift" "$project/Sources/TypingPreferences.swift" \
  "$project/Tests/TypingPreferences/main.swift" -o "$build/TypingPreferences"
"$build/TypingPreferences"

xcrun swiftc -swift-version 5 -D TESTS -target arm64-apple-macosx27.0 -module-cache-path "$build/swift-cache" \
  "$project"/Sources/*.swift "$project/Tests/Update/Update.swift" -o "$build/Update"
"$build/Update"

# Isolate GitHub and macOS notifications using a simulated clock and test domains.
for test in UpdateMonitor UpdateReminders; do
    xcrun swiftc -swift-version 5 -D TESTS -target arm64-apple-macosx27.0 -module-cache-path "$build/swift-cache" \
        "$project"/Sources/*.swift "$project/Tests/$test/main.swift" -o "$build/$test"
    "$build/$test"
done
