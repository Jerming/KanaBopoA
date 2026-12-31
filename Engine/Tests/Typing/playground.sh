#!/bin/bash
# Optional on-device test window. Use only after Engine/test.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
out=$(cd "$1" && pwd -P)
sources=("$out"/Source.*/Source)
probes=("$out"/Typing.*/ProbeList)
[[ ${#sources[@]} -eq 1 && ${#probes[@]} -eq 1 && -f "${probes[0]}" ]]
app="$out/小古注音試打.app"
[[ ! -e "$app" ]]
scratch=$(mktemp -d "$out/Playground.XXXXXXXX")
dest="$app/Contents"
mkdir -p "$dest/MacOS"
cp -R "$(dirname "${probes[0]}")/Probe.app/Contents/Resources" "$dest/"
cp -R "$out/Engine.xcarchive/Products/Applications/KanaBopoAIME.app/Contents/Resources/Notices" "$dest/Resources/"
cp "$here/../../../Artwork/AppIcon.icns" "$dest/Resources/"
cat > "$dest/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.xiaogu.playground</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>小古注音試打</string>
<key>CFBundleExecutable</key><string>Playground</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hant</string>
</dict></plist>
PLIST
xcrun clang -target arm64-apple-macos27.0 -fobjc-arc -fmodules -fmodules-cache-path="$scratch/ClangCache" \
    -Wno-protocol -I "${sources[0]}" -c "$here/Playground.m" -o "$scratch/Lab.o"
xcrun swiftc -target arm64-apple-macosx27.0 -module-cache-path "$scratch/SwiftCache" \
    -Xlinker -e -Xlinker _labMain -Xlinker -filelist -Xlinker "${probes[0]}" -Xlinker -no_warn_duplicate_libraries \
    -Xlinker -dead_strip "$scratch/Lab.o" -lc++ -framework InputMethodKit -framework Cocoa -o "$dest/MacOS/Playground"
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"
