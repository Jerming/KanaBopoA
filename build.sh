#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
xcodebuild -project "KanaBopoA.xcodeproj" -scheme "KanaBopoA" \
  -configuration Release -destination 'platform=macOS' -derivedDataPath "${1:-$PWD/.build}" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build
