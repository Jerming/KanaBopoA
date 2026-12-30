#!/bin/bash
# Build the complete local development app. Never register or launch either target.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p "${1:-$PWD/.build}"
build=$(cd "${1:-$PWD/.build}" && pwd -P)
engine=$(mktemp -d "$build/IME.XXXXXXXX")
./Engine/build.sh "$engine"
app="$build/Build/Products/Release/あㄅA 輸入切換.app"
ime="$engine/Engine.xcarchive/Products/Applications/KanaBopoAIME.app"
xcodebuild -project KanaBopoA.xcodeproj -scheme KanaBopoA \
  -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$build" \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS=LOCAL_ENGINE_BUILD \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build
/usr/bin/ditto -c -k --keepParent --noextattr --noacl --norsrc "$ime" "$engine/KanaBopoA-IME.zip"
cp "$engine/KanaBopoA-IME.zip" "$app/Contents/Resources/"
for code in zh-Hant zh-Hans en ja; do
  mkdir -p "$app/Contents/Resources/$code.lproj"
  cp "$code.lproj/InfoPlist.strings" "$app/Contents/Resources/$code.lproj/"
done
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
/usr/bin/codesign --force --sign - --options runtime --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict "$app"
printf 'Local development build: %s\n' "$app"
