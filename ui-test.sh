#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="${1:-$PWD/.build/UITests}"
mkdir -p "$out/docs"
cp docs/index.html docs/privacy.html "$out/docs/"
xcrun swiftc -swift-version 5 -D TESTS -target "$(uname -m)-apple-macosx14" -module-cache-path "$out/cache" Sources/*.swift Tests/UI/main.swift -o "$out/preview"
"$out/preview" "$out"
