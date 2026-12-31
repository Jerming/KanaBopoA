"""Reintroduce old behavior in memory. Do not modify either source tree."""
from functools import lru_cache
from pathlib import Path
import runpy
import sys
from unittest.mock import patch


def main(src):
    contract = runpy.run_path(str(Path(__file__).resolve().parents[1] / "contract.py"))
    check = contract["check"]
    error = contract["ContractError"]
    read = lru_cache(maxsize=None)(contract["read_text"])
    root = contract["ROOT"]
    ime = src / "Source"
    app = root / "Sources"
    check(src, read)
    passed = 0

    def blocked(label, loader=read):
        nonlocal passed
        try:
            check(src, loader)
        except error as issue:
            if label not in str(issue):
                raise AssertionError(f"Expected {label!r}, got {issue}") from issue
            passed += 1
        else:
            raise AssertionError(f"Regression incorrectly accepted: {label}")

    def change(path, old, new, label):
        text = read(path)
        if old and old not in text:
            raise AssertionError(f"Invalid test fixture: {path.name} lacks {old!r}")
        changed = text.replace(old, new) if old else text + "\n" + new
        blocked(label, lambda p: changed if p == path else read(p))

    project = src / "McBopomofo.xcodeproj/project.pbxproj"
    host_project = root / "KanaBopoA.xcodeproj/project.pbxproj"
    plist = ime / "McBopomofo-Info.plist"
    controller = ime / "InputMethodController.swift"
    prefs = ime / "Preferences.swift"
    typing = app / "TypingPreferences.swift"
    delegate = ime / "AppDelegate.swift"
    hook = ime / "PhraseHook.swift"

    change(ime / "Data/BPMFPunctuations.txt", "", "あ _kana_a 0.0", "kana dictionary")
    change(ime / "InputState.swift", "", "class IcuTransform: InputState {}", "IcuTransform")
    change(ime / "KeyHandler.mm", "", "NSStringTransformLatinToKatakana;", "NSStringTransformLatinTo")
    change(ime / "zh-Hant.lproj/Localizable.strings", "", '"Quick Text Transform" = "文字轉換";', "Quick Text Transform")
    change(project, "", "path = PreferencesWindowController.swift;", "PreferencesWindowController")
    change(project, "", 'path = "add-phrase-hook.sh";', "add-phrase-hook")
    # Even an unreferenced, zero-length legacy script is a packaging regression.
    exists = Path.exists
    with patch.object(Path, "exists", lambda p: p == ime / "add-phrase-hook.sh" or exists(p)):
        blocked("Retired default script")
    change(prefs, 'kAddPhraseHookPath, defaultValue: ""', 'kAddPhraseHookPath, defaultValue: "/tmp/hook"', "IME defaults")
    change(hook, "O_NOFOLLOW_ANY", "O_NOFOLLOW", "custom hook")
    change(ime / "InputMethodController+KeyHandlerDelegate.swift", "guard Preferences.addPhraseHookEnabled",
           "guard true", "hook entry")
    change(typing, 'read("AddPhraseHookEnabled", false)', 'read("AddPhraseHookEnabled", true)', "host defaults")
    change(prefs, "kBig5InputEnabledKey, defaultValue: false", "kBig5InputEnabledKey, defaultValue: true", "IME defaults")
    change(typing, 'read("Big5InputEnabled", false)', 'read("Big5InputEnabled", true)', "host defaults")
    change(delegate, "settingsRoute.show", "preferencesWindow.show", "settings")
    change(delegate, "InfoCollector.generate()", '""', "settings")
    change(delegate, "", "func checkForUpdate() {}", "checkForUpdate")
    for key in ("UpdateInfoEndpoint", "InputMethodServerPreferencesWindowControllerClass"):
        change(plist, "<key>CFBundleName</key>", f"<key>{key}</key><string>retired</string><key>CFBundleName</key>", "settings bypass")
    change(ime / "Base.lproj/InfoPlist.strings", "小古注音", "小麥注音", "Base")
    change(ime / "LanguageModelManager.mm", "NSDataWritingWithoutOverwriting", "NSDataWritingAtomic", "phrase files")
    change(ime / "InputCaret.swift", "!IsSecureEventInputEnabled()", "true", "native caret")
    change(ime / "SettingsRoute.swift", "SecStaticCodeCheckValidity(", "unchecked(", "settings identity")
    change(controller, "TypoHighlight.presentation(", "ignored(", "active composition")
    change(controller, "presentation.marked, selectionRange", "state.attributedString, selectionRange", "marked text")
    change(controller, "tooltip: presentation.tooltip,", "tooltip: state.tooltip,", "marked text")
    change(controller, "!secureInput()", "true", "TypoHighlight not integrated")
    change(typing, 'read("HighlightTypos", true)', 'read("HighlightTypos", false)', "host defaults")
    change(app / "InputEngine.swift", "Kotoeri.RomajiTyping.Japanese", "Other", "languages")
    change(app / "GlobalShortcut.swift", "kVK_ANSI_2", "kVK_ANSI_1", "shortcuts")
    change(app / "App.swift", "importing: false", "importing: true", "app")
    change(app / "App.swift", "caret.start()", "// caret.start()", "app")
    change(app / "SmartCaret.swift", "kAXSecureTextFieldSubrole", "unprotected", "protected fields")
    change(app / "UpdatePackage.swift", "source=Notarized Developer ID", "unverified", "updates")
    change(host_project, "LayoutDetector.swift", "Inert.swift", "not compiled")
    change(host_project, "path = LayoutRecovery.swift;", "path = Other/LayoutRecovery.swift;",
           "unresolved source reference")
    change(host_project, 'path = LayoutRecovery.swift; sourceTree = "<group>";',
           "path = LayoutRecovery.swift; sourceTree = SOURCE_ROOT;", "unexpected source location")
    change(host_project, "path = Sources;", "path = Other;", "expected source group")
    change(project, "path = InputCaret.swift;", "path = Other/InputCaret.swift;", "unresolved source reference")
    # Redirect the engine's build file to the identically named installer delegate.
    change(project, "fileRef = D427F76B278CA1BA004A2160", "fileRef = D4F0BBE0279AF8B30071253C",
           "unexpected source location")
    change(app / "LayoutDetector.swift", "LayoutWeights.json.utf8", "remoteData", "local classifier")
    for altered in ('true || storage.bool(forKey: "fixLayout")', 'storage.bool(forKey: "fixLayout") || true'):
        change(app / "Model.swift", 'storage.bool(forKey: "fixLayout")', altered, "recovery opt-in default")
    recovery = app / "LayoutRecovery.swift"
    change(recovery, "let active = model.prefs.fixLayout &&", "let active =", "recovery opt-in")
    change(recovery, "guard active else", "guard true else", "recovery opt-in")
    change(recovery, "guard trusted, let pid", "guard let pid", "recovery opt-in")
    change(recovery, "model.prefs.fixLayout, !model.inputBusy", "!model.inputBusy", "recovery opt-in")
    change(recovery, "isCurrent(expected), self.model.prefs.fixLayout", "isCurrent(expected)", "recovery opt-in")
    change(recovery, "!protected && [kAXTextFieldRole", "[kAXTextFieldRole", "recovery privacy")
    change(recovery, 'subrole == "AXStandardTextField"', 'subrole == "AXSecureTextField"', "recovery privacy")
    change(recovery, "AXProtectedContent", "AXTitle", "recovery privacy")
    change(recovery, "kind[2] as? Bool == true", "false", "recovery privacy")
    change(recovery, "guard !IsSecureEventInputEnabled(), AXIsProcessTrusted()",
           "guard AXIsProcessTrusted()", "recovery privacy")
    change(recovery, "!IsSecureEventInputEnabled() &&", "true &&", "recovery privacy")
    change(recovery, "guard isWritable, matches(selection)", "guard matches(selection)", "recovery privacy")
    change(recovery, "matches(selection), valid(), write(new)", "select(span), write(new)", "recovery privacy")
    change(recovery, "field.text(appended) == new", "true", "recovery privacy")
    change(recovery, "staged.matches(span), both(staged)", "staged.matches(span)", "recovery privacy")
    change(recovery, "final.selection == end", "true", "recovery privacy")
    change(recovery, "final.text(result) == new", "true", "recovery privacy")
    change(recovery, "guard ok else", "guard true else", "recovery privacy")
    change(recovery, "", "down.postToPid(pid)", "recovery privacy")
    change(src / "Packages/OpenCCBridge/Sources/OpenCCBridge/OpenCCBridge.swift",
           "!result.isEmpty", "true", "nonempty conversion")
    change(recovery, "text(span) == old", "true", "recovery privacy")
    change(recovery, "!native && unchanged && valid()", "true", "IMK unchanged only")
    change(recovery, "guard !ok, ignored, case", "guard !ok, case", "IMK unchanged only")
    change(controller, "client.bundleIdentifier() == id", "true", "IMK edit checks")
    change(controller, "prior.editor == req.editor", "true", "IMK edit checks")
    change(app / "NativeTransport.swift", "trusted(fd, id: host)", "true", "authenticated IMK delivery")
    change(app / "NativeTransport.swift", "trusted(fd, id: ime, pid: pid)", "true", "authenticated IMK delivery")
    change(recovery, "detector.detect(raw)", "ignored(raw)", "recovery privacy")
    change(recovery, "", "NSPasteboard.general.clearContents()", "recovery privacy")
    change(app / "App.swift", "layoutRecovery?.refresh()", "()", "recovery wiring")
    change(recovery, "RomajiDetector.detect(raw)", "nil", "Japanese recovery")
    change(recovery, "Kotoeri.RomajiTyping.Japanese", "Other", "Japanese recovery")
    change(recovery, "match.target(in: model.engine)", "model.engine.conversionTarget", "Japanese recovery")
    change(app / "RomajiDetector.swift", "", "URLSession.shared", "local romaji")
    print(f"Verified clean integration and rejected {passed} source regressions")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: contract_test.py PATCHED_SOURCE")
    main(Path(sys.argv[1]).resolve())
