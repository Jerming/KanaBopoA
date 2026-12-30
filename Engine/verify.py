"""Verify the IMK target without launching or registering it."""
from pathlib import Path
import plistlib
import subprocess
import sys

app = Path(sys.argv[1])
contents = app / "Contents"
resources = contents / "Resources"
executable = contents / "MacOS/KanaBopoAIME"
domain = "local.jerming.inputmethod.KanaBopoA"


def require(test, reason):
    if not test:
        raise SystemExit(reason)


with (contents / "Info.plist").open("rb") as file:
    plist = plistlib.load(file)
values = {
    "CFBundleIdentifier": domain,
    "TISInputSourceID": domain,
    "InputMethodConnectionName": "KanaBopoA_1_Connection",
    "CFBundleExecutable": "KanaBopoAIME",
    "LSMinimumSystemVersion": "27.0",
    "CFBundleShortVersionString": "1.4",
    "CFBundleVersion": "10",
}
for key, expected in values.items():
    require(plist.get(key) == expected, f"Unexpected {key}")
require("UpdateInfoEndpoint" not in plist, "Unexpected upstream updater")
modes = plist["ComponentInputModeDict"]["tsInputModeListKey"]
require(set(modes) == {domain + ".Bopomofo", domain + ".PlainBopomofo"}, "Unexpected TIS modes")
for mode, properties in modes.items():
    require(properties["tsInputModeDefaultStateKey"] == mode.endswith(".Bopomofo"), mode)
for name in ["data.txt", "data-plain-bpmf.txt", "associated-phrases-v2.txt"]:
    require((resources / name).stat().st_size > 0, f"Empty dictionary: {name}")
require(any((resources / "SwiftyOpenCC_OpenCC.bundle").rglob("*.ocd2")), "Missing OpenCC data")
for notice in (Path(__file__).parent / "Notices").glob("*.txt"):
    require((resources / "Notices" / notice.name).read_bytes() == notice.read_bytes(), notice.name)
require(subprocess.check_output(["/usr/bin/lipo", "-archs", executable]).split() == [b"arm64"],
        "Expected a native arm64 build")
for entry in app.rglob("*"):
    require(not entry.is_symlink(), f"Symlink in app: {entry.name}")
    if entry.is_file():
        data = entry.read_bytes()
        require(b"/Users/" not in data and b"/private/var/folders/" not in data,
                f"Local build path in {entry.name}")
print("Verified KanaBopoAIME 1.4 (10), macOS 27 arm64, dictionaries and notices")
