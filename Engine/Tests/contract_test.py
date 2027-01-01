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
    change(ime / "TypoHighlight.swift", "!secureInput()", "true", "TypoHighlight not integrated")
    change(ime / "CompositionAdvice.swift", "generation == advice.generation", "true", "advice lifecycle")
    change(ime / "CompositionAdvice.swift", "live.markedRange()", "NSMakeRange(0, 0)", "advice lifecycle")
    change(ime / "CompositionAdvice.swift", "self?.advice.context", '""', "advice lifecycle")
    change(ime / "CompositionAdvice.swift", "LocalAdvisor.advise(", "unknown.request(", "one inference")
    change(ime / "CompositionAdvice.swift", "", "await LocalAdvisor.advise(request)", "one inference")
    change(ime / "LocalAdvisor.swift", "", "await other.respond(to: input)", "one inference")
    change(ime / "LocalAdvisor.swift", "checkedSuggestion(in: selection,", "checkedSuggestion(in: input,", "one inference")
    change(controller, "handleAdviceKey(event, client: client)", "nil", "advice lifecycle")
    change(ime / "KeyHandler.mm", "applyCompositionOption:", "ignore:", "IMK native options")
    change(ime / "KeyHandler.h", "", "- (id)decodeZhuyin:(id)keys;", "retired mixed input")
    change(ime / "CompositionAdvice.swift", "LocalAdvisor.isHan(original)", "true", "advice lifecycle")
    change(typing, "", 'let key = "MixedInput"', "retired mixed input")
    change(project, "", "path = Japanese.tsv;", "retired mixed input")
    change(ime / "CompositionAdvice.swift", "current == anchor", "true", "advice lifecycle")
    change(ime / "Composition.swift", "current == anchor", "true", "advice lifecycle")
    change(ime / "CompositionAdvice.swift", "target.markedRange()", "NSMakeRange(0, 0)", "advice lifecycle")
    change(ime / "CompositionAdvice.swift", "fix.applying(to: text, at: anchor)", "text", "advice lifecycle")
    change(controller, "guard ownsComposition(client) else", "guard true else", "single IMK writer")
    change(ime / "CompositionAdvice.swift", "", "other.insertText(text)", "single IMK writer")
    change(ime / "LocalAdvisor.swift", "SystemLanguageModel.default", "remoteModel", "one inference")
    change(typing, 'read("HighlightTypos", true)', 'read("HighlightTypos", false)', "host defaults")
    change(app / "InputEngine.swift", "Kotoeri.RomajiTyping.Japanese", "Other", "languages")
    change(app / "GlobalShortcut.swift", "kVK_ANSI_2", "kVK_ANSI_1", "shortcuts")
    change(app / "App.swift", "importing: false", "importing: true", "app")
    change(app / "App.swift", "caret.start()", "// caret.start()", "app")
    change(app / "SmartCaret.swift", "kAXSecureTextFieldSubrole", "unprotected", "protected fields")
    change(app / "UpdatePackage.swift", "source=Notarized Developer ID", "unverified", "updates")
    change(host_project, "HUD.swift", "Inert.swift", "not compiled")
    change(host_project, "path = SmartCaret.swift;", "path = Other/SmartCaret.swift;",
           "unresolved source reference")
    change(host_project, 'path = SmartCaret.swift; sourceTree = "<group>";',
           "path = SmartCaret.swift; sourceTree = SOURCE_ROOT;", "unexpected source location")
    change(host_project, "path = Sources;", "path = Other;", "expected source group")
    change(project, "path = InputCaret.swift;", "path = Other/InputCaret.swift;", "unresolved source reference")
    # Redirect the engine's build file to the identically named installer delegate.
    change(project, "fileRef = D427F76B278CA1BA004A2160", "fileRef = D4F0BBE0279AF8B30071253C",
           "unexpected source location")
    change(app / "SmartCaret.swift", "model.setCapsLock(", "ignore(", "Caps Lock indicator")
    change(host_project, "CapsLock.swift", "Inert.swift", "not compiled")
    change(project, "", "path = CapsLock.swift;", "IME project")
    for target in (host_project, project):
        change(target, "CaretPositionChannel.swift", "Inert.swift", "not compiled")
    change(ime / "CaretPositionChannel.swift", "", "/* drift */", "shared caret position source")
    change(ime / "InputCaret.swift", "CaretPositionChannel.send(point, owner: pid)",
           "CaretPositionChannel.send(point, owner: 0)", "native caret geometry")
    change(ime / "InputCaret.swift", "send(origin, owner)", "send(nil, owner)", "native caret geometry")
    change(ime / "InputCaret.swift", "CaretPlacement.origin(", "other(", "native caret geometry")
    change(app / "SmartCaret.swift", "CaretPlacement.origin(", "other(", "shared caret placement")
    for action in ('self.notify("advance")', "window.onActivateGlyph = action", "InputCaretPanel()",
                   "NSImage()", "keyHandler.clear()", "toggleConversion()", "client.selectedRange()"):
        change(ime / "InputCaret.swift", "", action, "position-only caret")
    change(app / "SmartCaret.swift", "window.onActivateGlyph", "window.otherAction", "host caret action")
    change(app / "SmartCaret.swift", "func nativePosition(", "func ignored(", "host caret action")
    change(app / "SmartCaret.swift", "", 'case "advance": model.advanceCaret()', "host caret action")
    change(app / "SmartCaret.swift", "", "model.toggleConversion()", "host caret action")
    for action in ("model.performDirect(3)", "model.toggleConversion()", "model.advanceCaret()"):
        change(app / "SmartCaret.swift", "model.next()", action, "host caret action")
    change(app / "HUD.swift", "model.next()", "model.performDirect(3)", "HUD source cycle")
    change(app / "Model.swift", "engine.next() ? .ok : .refused", "engine.direct(3)", "shared source cycle")
    change(app / "InputEngine.swift", "return select(next)", "return direct(3) == .ok", "source-only selection")
    blocked("caret glyph action", lambda p: read(p).replace("#selector(activateGlyph)", "nil")
            if p.name == "CapsLock.swift" else read(p))
    for mutation in (("ignoresMouseEvents = false", "ignoresMouseEvents = true"),
                     ("_, current in current", "_, _ in false"), ("surface.addSubview(button)", "")):
        blocked("Caps Lock source", lambda p: read(p).replace(*mutation)
                if p.name == "CapsLock.swift" else read(p))
    for mutation in ("IOHIDSetModifierLockState(", "CapsLockSwitch.toggle()"):
        blocked("single Caps Lock writer", lambda p: read(p) + "\n" + mutation
                if p.name == "CapsLock.swift" else read(p))
    blocked("Caps Lock writer", lambda p: read(p).replace("IOHIDGetModifierLockState", "unchecked")
            if p.name == "CapsLock.swift" else read(p))
    blocked("Caps Lock caret action", lambda p: read(p).replace("#selector(clicked)", "nil")
            if p.name == "CapsLock.swift" else read(p))
    change(app / "HUD.swift", "case 3: onToggleCapsLock()", "case 3: break", "Caps Lock HUD action")
    for target in ("HUD.swift", "SmartCaret.swift", "Model.swift"):
        change(app / target, "", "CapsLockSwitch.toggle()", "Caps Lock must only toggle")
    for access in ("CapsLockSwitch.toggle()", "CapsLockSwitch.isOn", "IOHIDSetModifierLockState(",
                   "IOHIDGetModifierLockState("):
        change(ime / "InputCaret.swift", "", access, "IME Caps Lock")
    for access in ("AXUIElementSetAttributeValue(field, key, value)", "kAXValueAttribute",
                   '"AXSelectedText"', "kAXStringForRangeParameterizedAttribute",
                   "kAXAttributedStringForRangeParameterizedAttribute", '"AXStringForTextMarkerRange"',
                   "CGEvent.tapCreate(", "event.postToPid(pid)", "IOHIDSetModifierLockState("):
        change(app / "SmartCaret.swift", "", access, "host editor access")
    change(app / "App.swift", "", "LayoutRecovery(model)", "retired layout conversion")
    change(app / "Model.swift", "", 'storage.bool(forKey: "fixLayout")', "retired layout conversion")
    change(app / "HUD.swift", "", "NativeTransport.connectToEngine()", "retired layout conversion")
    for receiver in ("NativeClient.activate(self)", "NativeTransport.listen(", "socket(AF_UNIX,"):
        change(controller, "currentClient = client", receiver, "retired IMK receiver")
    change(src / "Packages/OpenCCBridge/Sources/OpenCCBridge/OpenCCBridge.swift",
           "!result.isEmpty", "true", "nonempty conversion")
    print(f"Verified clean integration and rejected {passed} source regressions")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: contract_test.py PATCHED_SOURCE")
    main(Path(sys.argv[1]).resolve())
