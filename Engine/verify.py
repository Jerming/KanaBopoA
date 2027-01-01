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
    "CFBundleDisplayName": "小古注音",
    "CFBundleName": "小古注音",
    "LSMinimumSystemVersion": "27.0",
    "CFBundleShortVersionString": "5.0.5",
    "CFBundleVersion": "50",
}
for key, expected in values.items():
    require(plist.get(key) == expected, f"Unexpected {key}")
require("UpdateInfoEndpoint" not in plist, "Unexpected upstream updater")
require("InputMethodServerPreferencesWindowControllerClass" not in plist, "IMK settings bypass")
modes = plist["ComponentInputModeDict"]["tsInputModeListKey"]
require(set(modes) == {domain + ".Bopomofo", domain + ".PlainBopomofo"}, "Unexpected TIS modes")
for mode, properties in modes.items():
    require(properties["tsInputModeDefaultStateKey"] == mode.endswith(".Bopomofo"), mode)
for locale in ("Base", "en", "zh-Hant"):
    metadata = resources / (locale + ".lproj") / "InfoPlist.strings"
    names = plistlib.loads(subprocess.check_output(["/usr/bin/plutil", "-convert", "xml1", "-o", "-", metadata]))
    strings = metadata.with_name("Localizable.strings")
    labels = plistlib.loads(subprocess.check_output(["/usr/bin/plutil", "-convert", "xml1", "-o", "-", strings]))
    title = "關於小古注音…" if locale == "zh-Hant" else "About 小古注音…"
    require(labels.get("About 小古注音…") == title, f"Unexpected {locale} About label")
    credits = metadata.with_name("Credits.rtf").read_bytes()
    require(b'https://github.com/Jerming/guBopomofo"' in credits and
            b'https://github.com/openvanilla/McBopomofo"' in credits and
            credits.count(b"HYPERLINK") == 3, f"Unexpected {locale} credits")
    sponsor = br'"https://jp.candyhouse.co"}}{\fldrslt Sponsored by CANDY HOUSE}'
    require(credits.rpartition(b"HYPERLINK")[2].lstrip().startswith(sponsor),
            f"Unexpected {locale} sponsor link or label")
    if locale != "en":
        nib = metadata.with_name("MainMenu.nib").read_bytes()
        require(b"openUnifiedSettings:" in nib and b"showSwitcherSettings:" not in nib,
                f"Unexpected {locale} settings action")
    for key in ("CFBundleName", "CFBundleDisplayName", domain):
        require(names.get(key) == "小古注音", f"Unexpected {locale} {key}")
    # TIS adds the input method's final component when forming its source ID.
    for prefix in (domain, domain + ".KanaBopoA"):
        require(names.get(prefix + ".Bopomofo") == "小古注音", locale)
        require(names.get(prefix + ".PlainBopomofo") == "小古傳統注音", locale)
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
require(not (resources / "add-phrase-hook.sh").exists(), "Unexpected bundled Git script")
for name in ["data.txt", "data-plain-bpmf.txt"]:
    require(b"_kana_" not in (resources / name).read_bytes(), f"Unused kana data in {name}")
binary = executable.read_bytes()
for token in (b"com.jerming.KanaBopoA.engine.caret", b"InputCaretPanel", b"InputCaretBadge",
              b"InputStateIcuTransform", b"PreferencesWindowController", b"PreferencesViewModel",
              b"MixedToken", b"MixedInput", b"JapaneseCandidates", b"decodeZhuyin:", b"pendingStandardKeys"):
    require(token not in binary, "Legacy component in engine: " + token.decode())
require(not (resources / "Japanese.tsv").exists() and not (resources / "Notices/Mozc.txt").exists(),
        "Unexpected foreign-language dictionary")
require(all(symbol in binary for symbol in [b"AdviceSession", b"compositionOptions", b"applyCompositionOption:",
        b"FoundationModels"]), "Missing on-device Zhuyin advice")
require(b"TypoHighlight" in binary and b"InputStateBig5" in binary, "Missing typing features")
require(b"showAbout:" in binary and b"orderFrontStandardAboutPanel:" not in binary,
        "Unexpected About action")
require(b"showPreferences:" in binary and b"openUnifiedSettings:" in binary and
        b"showSwitcherSettings:" not in binary, "Unexpected IMK settings route")
require(b"switcherUpdate:" in binary and b"availableUpdateVersion" in binary and
        b"checkedCurrentVersion" in binary,
        "Missing IMK update menu action or release indicator")
for channel in (b"com.jerming.KanaBopoA.engine.action", b"local.jerming.TypeSwitchMini.present",
                b"com.jerming.KanaBopoA.switcher.action", b"local.jerming.TypeSwitchMini.caret.",
                b"com.jerming.KanaBopoA.engine.preferences", b"com.jerming.KanaBopoA.engine.conversionChanged"):
    require(channel in binary, f"Missing channel {channel!r}")
print("Verified 小古注音 5.0.5 (50), macOS 27 arm64, dictionaries, unified settings, menus and notices")
