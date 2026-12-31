#!/bin/bash
# Build only. No install, input-source registration or developer credentials.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: $0 OUTPUT_DIRECTORY [McBopomofo.tar.gz]" >&2
    exit 2
fi
engine=$(cd "$(dirname "$0")" && pwd -P)
mkdir -p "$1"
out=$(cd "$1" && pwd -P)
if [[ -e "$out/Engine.xcarchive" || -L "$out/Engine.xcarchive" ]]; then
    echo "Use a fresh directory to preserve the existing Engine.xcarchive." >&2
    exit 1
fi

src=$(mktemp -d "$out/Source.XXXXXXXX")
/usr/bin/python3 -I -B "$engine/upstream.py" --prepare "$src" "${@:2}"
/usr/bin/python3 -I -B "$engine/Tests/contract_test.py" "$src"
"$engine/feature-tests.sh"
cd "$src"
project=McBopomofo.xcodeproj

# Pin every SwiftPM source dependency. The package products are linked statically.
# Map __FILE__ in the C++ error strings to a stable, machine-independent path.
prefix_map="\"-ffile-prefix-map=$out=/KanaBopoA\""
if [[ "$out" == /private/tmp/* ]]; then
    prefix_map="$prefix_map \"-ffile-prefix-map=${out#/private}=/KanaBopoA\""
fi
xcodebuild -project "$project" -scheme McBopomofo -configuration Release \
    -destination generic/platform=macOS -archivePath "$out/Engine.xcarchive" \
    -derivedDataPath "$out/Derived" -clonedSourcePackagesDirPath "$out/Packages" \
    -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
    ARCHS=arm64 MACOSX_DEPLOYMENT_TARGET=27.0 ENABLE_HARDENED_RUNTIME=YES \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    "OTHER_CPLUSPLUSFLAGS=\$(inherited) $prefix_map" archive

app="$out/Engine.xcarchive/Products/Applications/KanaBopoAIME.app"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/python3 -I "$engine/verify.py" "$app"
