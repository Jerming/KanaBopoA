#!/bin/bash
# Run against the output of build.sh. No IMK registration or access to user dictionaries.
set -euo pipefail
if [[ $# -ne 1 ]]; then
    echo "Usage: $0 ENGINE_BUILD_DIRECTORY" >&2
    exit 2
fi
engine=$(cd "$(dirname "$0")" && pwd -P)
out=$(cd "$1" && pwd -P)
app="$out/Engine.xcarchive/Products/Applications/KanaBopoAIME.app"
resources="$app/Contents/Resources"
products="$out/Derived/Build/Intermediates.noindex/ArchiveIntermediates/McBopomofo/BuildProductsPath/Release"
tests=$(mktemp -d "$out/Tests.XXXXXXXX")
xcrun swiftc -module-cache-path "$tests/Cache" -target arm64-apple-macosx27.0 \
    "$out"/Source.*/Source/MenuAction.swift "$out"/Source.*/Source/InputCaret.swift \
    "$engine/Tests/MenuActions.swift" "$engine/Tests/BadgeRendering.swift" -o "$tests/MenuActions"
"$tests/MenuActions" "$tests"
cp -R "$resources/SwiftyOpenCC_OpenCC.bundle" "$tests/"
xcrun swiftc -module-cache-path "$tests/Cache" -target arm64-apple-macosx27.0 \
    -I "$products" -I "$out/Packages/checkouts/SwiftyOpenCC/Sources/copencc/include" \
    "$engine/Tests/main.swift" "$products/OpenCCBridge.o" "$products/OpenCC.o" \
    "$products/copencc.o" -lc++ -o "$tests/Conversion"
"$tests/Conversion"

cmake -S "$out"/Source.*/Source -B "$tests" -DENABLE_TEST=ON \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=27.0
cmake --build "$tests" --parallel 4
cp "$resources/data.txt" "$tests/Engine/data.txt"
ctest --test-dir "$tests" --output-on-failure --no-tests=error
