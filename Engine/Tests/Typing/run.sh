#!/bin/bash
# Link the archive's own object files without main.o. No registration, real
# input event delivery, IMK server, installed IME or user dictionary is used.
set -euo pipefail
if [[ $# != 1 ]]; then
    echo "Usage: bash Engine/Tests/Typing/run.sh ENGINE_BUILD_DIRECTORY" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd -P)
out=$(cd "$1" && pwd -P)
sources=("$out"/Source.*/Source)
[[ ${#sources[@]} -eq 1 && -f "${sources[0]}/KeyHandler.h" ]] || {
    echo "Expected one prepared IME source directory" >&2
    exit 1
}
release="$out/Derived/Build/Intermediates.noindex/ArchiveIntermediates/McBopomofo"
objects="$release/IntermediateBuildFilesPath/McBopomofo.build/Release/McBopomofo.build/Objects-normal/arm64"
resources="$out/Engine.xcarchive/Products/Applications/KanaBopoAIME.app/Contents/Resources"
scratch=$(mktemp -d "$out/Typing.XXXXXXXX")
cd "$scratch"
contents="$scratch/Probe.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/zh-Hant.lproj" Home Phrases Temp
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.xiaogu.typing.$(/usr/bin/uuidgen)</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hant</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
for data in data data-plain-bpmf associated-phrases-v2 bpmfvs-pua bpmfvs-variants; do
    cp "$resources/$data.txt" "$contents/Resources/"
done
cp "$resources/zh-Hant.lproj/Localizable.strings" "$contents/Resources/zh-Hant.lproj/"
cp -R "$resources/SwiftyOpenCC_OpenCC.bundle" "$contents/Resources/"
# Force a predictable wrong homophone into this test's temporary dictionary.
printf '迫不急待 ㄆㄛˋ-ㄅㄨˋ-ㄐㄧˊ-ㄉㄞˋ\n' > Phrases/data.txt
printf '# test\n' > Phrases/exclude-phrases.txt
printf '# test\n' > Phrases/exclude-phrases-plain-bpmf.txt
awk '/\/main\.o$/ { skipped++; next } { print } END { if (skipped != 1) exit 1 }' \
    "$objects/KanaBopoAIME.LinkFileList" > ProbeList
xcrun clang -target arm64-apple-macos27.0 -fobjc-arc -fmodules -fmodules-cache-path="$scratch/ClangCache" \
    -Wno-protocol -I "${sources[0]}" -c "$here/Probe.m" -o Probe.o
xcrun swiftc -target arm64-apple-macosx27.0 -module-cache-path "$scratch/SwiftCache" \
    -Xlinker -e -Xlinker _probeMain -Xlinker -filelist -Xlinker "$scratch/ProbeList" -Xlinker -no_warn_duplicate_libraries \
    -Xlinker -dead_strip Probe.o -lc++ -framework InputMethodKit -framework Cocoa \
    -o "$contents/MacOS/Probe"
env -i HOME="$scratch/Home" CFFIXED_USER_HOME="$scratch/Home" TMPDIR="$scratch/Temp" \
    PATH=/usr/bin:/bin "$contents/MacOS/Probe"
