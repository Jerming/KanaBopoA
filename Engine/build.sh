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

revision=f5ba010ce8795d283ee336ca7d16380f200bd2ec
sha256=bdb9df20bc94916777545e97feca6a4ccf19c5170635eae3c501f4a151d98efa
src=$(mktemp -d "$out/Source.XXXXXXXX")
archive="$src/McBopomofo.tar.gz"
if [[ $# -eq 2 ]]; then
    cp "$2" "$archive"
else
    /usr/bin/curl -q -fsSL --proto '=https' --retry 2 --max-time 120 \
        "https://codeload.github.com/openvanilla/McBopomofo/tar.gz/$revision" -o "$archive"
fi
cd "$src"
echo "$sha256  McBopomofo.tar.gz" | /usr/bin/shasum -a 256 -c -
/usr/bin/tar -xzf "$archive" --strip-components 1
/usr/bin/patch -f -F0 -p1 < "$engine/KanaBopoA.patch"
cmp LICENSE.txt "$engine/Notices/McBopomofo.txt"
cmp ACKNOWLEDGEMENTS.md "$engine/Notices/Acknowledgements.txt"
cmp "$engine/../LICENSE" "$engine/Notices/XiaoGu.txt"
cp -R "$engine/Notices" Source/
cp "$engine/MenuAction.swift" "$engine/InputCaret.swift" "$engine/AboutPanel.swift" "$engine/SettingsRoute.swift" Source/
for locale in Base en; do
    cp "$engine/Credits.rtf" "Source/$locale.lproj/Credits.rtf"
done
cp "$engine/Credits-zh-Hant.rtf" Source/zh-Hant.lproj/Credits.rtf
project=McBopomofo.xcodeproj
locks="$project/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$locks"
cp "$engine/Package.resolved" "$locks/"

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
