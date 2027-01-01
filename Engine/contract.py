"""Fail before compiling if an upstream update undoes a guBopomofo integration."""
from pathlib import Path
import plistlib
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
IME = "local.jerming.inputmethod.KanaBopoA"
HOST = "local.jerming.TypeSwitchMini"


class ContractError(ValueError):
    pass


def require(condition, reason):
    if not condition:
        raise ContractError(reason)


def read_text(path):
    return path.read_text(encoding="utf-8")


def code(text):
    # Ignore layout and comments, including Xcode's descriptive file comments.
    # Keep quoted text intact (notably URLs and spaces in menu titles).
    return re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/|\s+',
                  lambda m: m[0] if m[0].startswith('"') else "", text, flags=re.S)


def expect(label, text, *tokens, forbidden=()):
    for token in tokens:
        require(token in text, f"{label}: missing {token!r}")
    for token in forbidden:
        require(token not in text, f"{label}: retired or unsafe {token!r}")


def target_sources(project, target, required, identifier, directory):
    # Follow the actual target → source phase → build files → file references.
    # Entries in a test target or an unattached PBXGroup do not count.
    objects = dict(re.findall(r'([0-9A-F]{24})=\{(isa=PBX[^{}]+)\};', project))
    targets = [obj for obj in objects.values() if obj.startswith("isa=PBXNativeTarget;")
               and re.search(fr';name="?{target}"?;', obj)]
    require(len(targets) == 1, f"{target}: missing or duplicate native target")

    def ids(obj, key):
        match = re.search(fr';{key}=\(([^)]*)\);', obj)
        require(match, f"{target}: missing {key}")
        return [ref for ref in match[1].split(",") if ref]

    def refs(obj, key):
        return [objects.get(ref, "") for ref in ids(obj, key)]

    # All reviewed Swift/ObjC++ entry points are direct children of Source
    # (IME) or Sources (host). Neither an installer file with the same basename
    # nor a file reference redirected outside this group is equivalent.
    main = re.findall(r';mainGroup=([0-9A-F]{24});', project)
    require(len(main) == 1 and ';projectDirPath="";' in project, f"{target}: project root")
    root = objects.get(main[0], "")
    require(root.startswith("isa=PBXGroup;") and ";path=" not in root and
            ';sourceTree="<group>";' in root, f"{target}: main group")
    groups = [g for g in refs(root, "children") if g.startswith("isa=PBXGroup;")
              and re.search(fr';path="?{directory.name}"?;', g) and ';sourceTree="<group>";' in g]
    require(len(groups) == 1, f"{target}: expected source group {directory.name}")
    members = set(ids(groups[0], "children"))
    required = set(required.split())

    phases = [p for p in refs(targets[0], "buildPhases") if p.startswith("isa=PBXSourcesBuildPhase;")]
    require(len(phases) == 1, f"{target}: unexpected source phases")
    files = set()
    for item in refs(phases[0], "files"):
        ref = re.search(r';fileRef=([0-9A-F]{24});', item)
        obj = objects.get(ref[1], "") if ref else ""
        path = re.search(r';path="?([^";/]+)"?;', obj)
        require(path and obj.startswith("isa=PBXFileReference;"), f"{target}: unresolved source reference")
        name = path[1]
        if name in required:
            require(ref[1] in members and ';sourceTree="<group>";' in obj and name not in files
                    and (directory / name).is_file() and not (directory / name).is_symlink(),
                    f"{target}: unexpected source location {name}")
        files.add(name)
    missing = required - files
    require(not missing, f"{target}: not compiled: {sorted(missing)}")
    expect(target, project, "PRODUCT_BUNDLE_IDENTIFIER=" + identifier + ";")
    return files


def check(src, read=read_text):
    source = src / "Source"
    host = ROOT / "Sources"

    def ime(name):
        return code(read(source / name))

    def app(name):
        return code(read(host / (name + ".swift")))

    project = code(read(src / "McBopomofo.xcodeproj/project.pbxproj"))
    files = target_sources(project, "McBopomofo", """
        main.swift AppDelegate.swift InputState.swift InputMethodController.swift
        InputMethodController+KeyHandlerDelegate.swift InputMethodController+CandidateControllerDelegate.swift
        Preferences.swift KeyHandler.mm LanguageModelManager.mm MenuAction.swift
        InputCaret.swift CaretPositionChannel.swift SettingsRoute.swift AboutPanel.swift PhraseHook.swift TypoHighlight.swift
        LocalAdvisor.swift Composition.swift CompositionAdvice.swift""", IME, source)
    expect("IME project", project, forbidden=("PreferencesWindowController.swift", "PreferencesView.swift",
                                             "PreferencesModel.swift", "add-phrase-hook.sh", "CapsLock.swift"))
    host_files = target_sources(code(read(ROOT / "KanaBopoA.xcodeproj/project.pbxproj")), "KanaBopoA", """
        App.swift Model.swift TypingPreferences.swift TypingSections.swift InputEngine.swift
        SmartCaret.swift CaretPositionChannel.swift CapsLock.swift GlobalShortcut.swift Settings.swift BundledInput.swift UpdatePackage.swift
        HUD.swift KeyboardIndex.swift ReleaseFeed.swift UpdateMonitor.swift UpdateReminders.swift Updater.swift""", HOST, host)

    meta = plistlib.loads(read(source / "McBopomofo-Info.plist").encode())
    main = plistlib.loads(read(ROOT / "Info.plist").encode())
    for key in ("CFBundleShortVersionString", "CFBundleVersion", "CFBundleDisplayName"):
        require(meta.get(key) and meta[key] == main.get(key), "Host/IME mismatch: " + key)
    require(meta["CFBundleDisplayName"] == meta.get("CFBundleName") == "小古注音" and
            meta.get("TISInputSourceID") == IME, "Unexpected IME identity")
    require(not {"UpdateInfoEndpoint", "UpdateInfoSite", "InputMethodServerPreferencesWindowControllerClass"}
            .intersection(meta), "Upstream updater or settings bypass")
    modes = meta["ComponentInputModeDict"]["tsInputModeListKey"]
    require(set(modes) == {IME + ".Bopomofo", IME + ".PlainBopomofo"} and
            all(item["tsInputModeDefaultStateKey"] is name.endswith(".Bopomofo")
                for name, item in modes.items()), "Unexpected input mode defaults")
    expect("IMK entry", ime("main.swift"), 'letkConnectionName="' + meta["InputMethodConnectionName"] + '"',
           "IMKServer(name:kConnectionName,bundleIdentifier:bundleID)")
    for locale in ("Base", "zh-Hant", "en"):
        folder = source / (locale + ".lproj")
        names = code(read(folder / "InfoPlist.strings"))
        expect(locale, names, 'CFBundleDisplayName="小古注音";', f'"{IME}"="小古注音";',
               f'"{IME}.Bopomofo"="小古注音";', f'"{IME}.KanaBopoA.Bopomofo"="小古注音";')
        expect(locale, read(folder / "Localizable.strings"), forbidden=("Quick Text Transform",))
        if locale != "en":
            expect(locale, read(folder / "MainMenu.xib"), 'selector="openUnifiedSettings:"',
                   forbidden=("showSwitcherSettings:", "checkForUpdate:"))

    # Limit code checks to production files. The archive also contains the
    # upstream installer, tests and disconnected preference view sources.
    units = {name: ime(name) for name in sorted(files)
             if name.endswith((".swift", ".mm")) and (source / name).is_file()}
    active = "\n".join(units.values())
    expect("IME", active, forbidden=("IcuTransform", "IcuTansform", "Quick Text Transform",
           "NSStringTransformLatinTo", "VersionUpdateApi", "checkForUpdate(", "UpdateInfoEndpoint",
           "PreferencesWindowController", "PreferencesViewModel", "defaultAddPhraseHookPath"))
    expect("kana dictionary", read(source / "Data/BPMFPunctuations.txt"), forbidden=("_kana_",))
    delegate = ime("AppDelegate.swift")
    expect("settings", delegate, "settingsRoute.show{", "openUnifiedSettings(", "XiaoGuAbout.show()",
           "case.systemReport:", "awaitInfoCollector.generate()+Preferences.createReport()",
           "tryreport.write(to:url", "NSWorkspace.shared.open(url)", "updateUserPhrases()")
    expect("settings identity", ime("SettingsRoute.swift"), "SecStaticCodeCheckValidity(",
           "kSecCSCheckNestedCode", "if!(awaitSelf.openHost()){fallback()}")
    expect("host actions", ime("MenuAction.swift"), f'letdomain="{HOST}"', "casepreferencesChanged",
           "casesystemReport", "notification.userInfo?.isEmpty!=false", "availableUpdateVersion")
    pref = ime("Preferences.swift")
    expect("IME defaults", pref, 'key:kBig5InputEnabledKey,defaultValue:false',
           'key:kAddPhraseHookEnabledKey,defaultValue:false', 'key:kAddPhraseHookPath,defaultValue:""',
           'appendingPathComponent("KanaBopoA/Engine")', "com.jerming.KanaBopoA.engine.conversionChanged")
    expect("IME shortcuts", ime("KeyHandler.mm"), "if(Preferences.big5InputEnabled)",
           "InputStateSelectingFeature", f'@"{IME}.Bopomofo"')
    expect("IME feature menu", ime("InputState.swift"), ".Big5(", ".SelectingDateMacro(", ".Number(")
    expect("phrase files", ime("LanguageModelManager.mm"), "NSDataWritingWithoutOverwriting",
           "Preferences.useCustomUserPhraseLocation", "Preferences.customUserPhraseLocation",
           forbidden=("removeItemAtPath:folderPath",))
    retired = source / "add-phrase-hook.sh"
    require(not retired.exists() and not retired.is_symlink(), "Retired default script exists")
    expect("hook entry", ime("InputMethodController+KeyHandlerDelegate.swift"),
           "guardPreferences.addPhraseHookEnabledelse{return}", "PhraseHook.run(script:script,",
           forbidden=("Process()", "/bin/sh"))
    expect("custom hook", ime("PhraseHook.swift"), "!isRetired(path)", "O_NOFOLLOW_ANY", "S_IFREG",
           "info.st_uid==geteuid()", "info.st_nlink==1", "S_IWGRP|S_IWOTH",
           "lethandle=openScript(script)", "process.standardInput=handle",
           forbidden=("git push", "git add", "git commit"))

    controller = ime("InputMethodController.swift")
    expect("IME controller", controller, "inputCaret.activate", "inputCaret.deactivate()",
           "recordInputCaret(textFrame)", "sendSwitcherAction(.update)", "小古注音設定…",
           "OpenCCBridge.shared.convertToSimplified(text)", "insertText(buffer,")
    expect("native caret", ime("InputCaret.swift"), "!IsSecureEventInputEnabled()",
           "SwitcherAction.caret.checked()==true", "proxy.attributes(forCharacterIndex:")
    begin = controller.find("privatefunchandle(state:InputState.Inputting,")
    end = controller.find("privatefunchandle(state:InputState.Marking,", begin)
    require(0 <= begin < end and controller.count("TypoHighlight.presentation(") == 1,
            "Highlight only the active composition")
    expect("marked text", controller[begin:end],
           "TypoHighlight.presentation(for:state.attributedString,cursorIndex:state.cursorIndex,tooltip:state.tooltip)",
           "setMarkedText(presentation.marked,selectionRange:NSMakeRange(Int(state.cursorIndex),0)",
           "show(tooltip:presentation.tooltip,", forbidden=("insertText(", "commit("))
    typo = code(read(ROOT / "Engine/TypoHighlight.swift"))
    require(ime("TypoHighlight.swift") == typo, "TypoHighlight not integrated")
    expect("typo privacy", typo, "!secureInput()", "IsSecureEventInputEnabled()",
           'defaults.object(forKey:"HighlightTypos")as?Bool??true', "suggestion.isEmpty",
           "original.string.utf16", "marked?.addAttributes(", forbidden=("URLSession", "AXUIElement",
           "NSPasteboard", "insertText(", "replaceCharacters(", "NSLog(", "print("))

    session, advice = ime("Composition.swift"), ime("CompositionAdvice.swift")
    pipeline = controller + session + advice
    require(sum(ime(f).count(".insertText(") for f in files if f.endswith(".swift")) == 1, "single IMK writer")
    expect("single IMK writer", controller, "guardownsComposition(client)else", "varbuffer=text", "!converted.isEmpty")
    # Checking a result before display and checking it again on Tab are separate
    # obligations. A matching expression in another file cannot satisfy either.
    expect("advice lifecycle", controller, "handleAdviceKey(event,client:client)",
           "advice.invalidate(clearContext:true)", "scheduleAdvice(for:state,", "event.type==.keyUp")
    expect("advice lifecycle", session, "range.length==text.utf16.count", "current==anchor")
    expect("advice lifecycle", advice, "keyHandler.compositionOptions()", "keyHandler.applyCompositionOption(",
           "generation==advice.generation", "live.markedRange()", "target.markedRange()", "fix.applying(to:text,at:anchor)",
           "current==anchor", "ObjectIdentifier(liveasAnyObject)==owner", "LocalAdvisor.isHan(original)",
           "!Task.isCancelled", "self?.advice.context", "LocalAdvisor.Request(context:context,current:original,candidates:options,",
           "selected.range.location==anchor.range.location", "text:result.selection")
    advisor = ime("LocalAdvisor.swift")
    expect("one inference", advisor, "SystemLanguageModel.default", "checkedSuggestion(in:selection,",
           "request.labels.firstIndex(of:label)", "session.respond(to:request.prompt,")
    require(advice.count("LocalAdvisor.advise(") == 1 and advisor.count("awaitinfer(") == 1 and
            (pipeline + advisor).count(".respond(") == 1, "one inference per composition")
    expect("IMK native options", ime("KeyHandler.mm"), "compositionOptions", "applyCompositionOption:")
    expect("retired mixed input", pipeline + ime("KeyHandler.mm") + ime("KeyHandler.h") + project +
           app("TypingPreferences") + app("TypingSections") + ime("LocalAdvisor.swift"),
           forbidden=("MixedInput", "mixedInput", "MixedToken", "JapaneseCandidates", "Japanese.tsv",
                      "decodeZhuyin:", "pendingStandardKeys", "isZhuyinPrefix:", "discardPendingReading",
                      "finishMixed(", "中英日混打"))
    require(not (source / "Japanese.tsv").exists() and not (source / "Notices/Mozc.txt").exists(),
            "retired mixed input resources")
    for module in ("LocalAdvisor", "Composition", "CompositionAdvice"):
        unit = code(read(ROOT / ("Engine/" + module + ".swift")))
        require(unit and ime(module + ".swift") == unit, "Missing smart input module " + module)
        expect("private composition", unit, forbidden=("AXUIElement", "NSPasteboard", "CGEvent",
               "URLSession", "NSLog(", "print(", "selectedRange(", "attributedSubstring(",
               "UserDefaults.standard.set(", "DistributedNotificationCenter", "IOHID", "socket("))
    expect("smart settings", session, 'object(forKey:"OnDeviceAdvice")')
    expect("on-device inference", advice, "!IsSecureEventInputEnabled()")
    settings = app("TypingPreferences")
    expect("host defaults", settings, 'read("Big5InputEnabled",false)', 'read("HighlightTypos",true)',
           'write("HighlightTypos",newValue)', 'read("AddPhraseHookEnabled",false)',
           'read("AddPhraseHookPath","")', 'appending(path:"KanaBopoA/Engine")',
           'read("UseCustomUserPhraseLocation",false)', "InputChoice.integratedDomain")
    expect("advice preferences", settings, 'read("OnDeviceAdvice",true)')
    expect("settings UI", app("TypingSections"), "$typing.onDeviceAdvice", "$typing.highlightTypos", "$typing.big5InputEnabled",
           "model.onEngineCommand?(.systemReport)")
    expect("app", app("App"), "caret.start()", "hud.show()", "monitor.start()", "sendToEngine(",
           "BundledInput.prepare(host:host,directory:BundledInput.folder,importing:false)")
    expect("install", app("BundledInput"), "tryUpdatePackage.verifyCode(app,identifier:InputChoice.integratedDomain",
           "letnewBuild=tryverify(incoming)", "guardcurrent<newBuildelse", "RENAME_SWAP", "RENAME_EXCL")
    expect("updates", app("UpdatePackage"), "anchor apple generic", "source=Notarized Developer ID")
    expect("shortcuts", app("GlobalShortcut"), "[kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4].map",
           "modifiers:UInt32(kEventKeyModifierFnMask)")
    expect("host model", app("Model"), "self.performDirect(index+1)", "engine.direct(number)",
           "!IsSecureEventInputEnabled()")
    expect("languages", app("InputEngine"), f'letintegratedDomain="{IME}"',
           'case2:target=sources.first{$0.id=="com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese"}',
           "case3,4:", "write?(number==4)")
    expect("protected fields", app("SmartCaret"), "kAXSecureTextFieldSubrole", "geometryOnly:true",
           "IsSecureEventInputEnabled()")
    expect("Caps Lock indicator", app("SmartCaret"),
           "model.setCapsLock(CapsLockSwitch.isOn)")
    channel = "CaretPositionChannel.swift"
    require(read(host / channel) == read(source / channel), "shared caret position source")
    expect("native caret geometry", ime("InputCaret.swift"), "CaretPositionChannel.send(point,owner:pid)",
           "send(origin,owner)", "CaretPlacement.origin(for:rect,")
    expect("shared caret placement", app("SmartCaret"), "CaretPlacement.origin(for:caret,")
    expect("position-only caret", ime("InputCaret.swift") + ime(channel), forbidden=(
        "CaretPanel", "InputCaretBadge", "NSImage", "NSPanel", "NSWindow", "NSView", "onActivateGlyph",
        '"advance"', "advanceCaret(", "keyHandler.clear(", "insertText(", "toggleConversion",
        "attributedSubstring(", "selectedRange(", "NSPasteboard"))
    expect("host caret action", app("SmartCaret"), "window.onActivateGlyph=",
           "model.next()", "funcnativePosition(",
           forbidden=('case"advance"', "model.toggleConversion()", "model.prefs.clickSwitch",
                      "model.performDirect(", "advanceCaret("))
    expect("HUD source cycle", app("HUD"), "case0wheremodel.prefs.clickSwitch:model.next()")
    expect("shared source cycle", app("Model"), "performInputAction{engine.next()?.ok:.refused}",
           forbidden=("advanceCaret(",))
    expect("source-only selection", app("InputEngine"),
           "Self.nextID(in:cyclingSources,after:id)else{returnfalse}returnselect(next)")
    # Only the host owns the panel and the hardware writer.
    caps = app("CapsLock")
    expect("Caps Lock writer", caps, "kIOHIDCapsLockState", "IOHIDGetModifierLockState(",
           "IOHIDSetModifierLockState(handle,selector,!current)")
    expect("Caps Lock source", caps, "staticvarisOn:Bool{withLockState{_,currentincurrent}}",
           "ignoresMouseEvents=false", "surface.addSubview(button)", forbidden=("CGEventSource.flagsState",))
    expect("Caps Lock caret action", caps, "{CapsLockSwitch.toggle()}", "button.action=#selector(clicked)",
           "guardisVisibleelse{return}onToggleCapsLock()")
    expect("caret glyph action", caps, "glyph.action=#selector(activateGlyph)", "surface.addSubview(glyph)",
           "guardisVisibleelse{return}onActivateGlyph()")
    require(caps.count("IOHIDSetModifierLockState") == 1 and caps.count("CapsLockSwitch.toggle") == 1,
            "single Caps Lock writer and caret action")
    expect("Caps Lock HUD action", app("HUD"), "{CapsLockSwitch.toggle()}", "case3:onToggleCapsLock()")
    expect("IME Caps Lock", active, forbidden=(
        "IOHIDSetModifierLockState", "IOHIDGetModifierLockState", "CapsLockSwitch"))
    # SmartCaret may ask about geometry. It must not read content, change
    # selections, or reintroduce a second writer for already committed text.
    for name in sorted(host_files):
        text = code(read(host / name))
        expect("host editor access", text, forbidden=(
            "AXUIElementSetAttributeValue(", "AXStringForRange", "AXAttributedStringForRange",
            "AXStringForTextMarkerRange", "AXAttributedStringForTextMarkerRange",
            "kAXValueAttribute", "kAXSelectedTextAttribute", '"AXValue"', '"AXSelectedText"',
            "CGEvent.tapCreate(", ".postToPid("))
        if name != "CapsLock.swift":
            expect("host editor access", text, forbidden=("IOHIDSetModifierLockState",))
            require(text.count("CapsLockSwitch.toggle") == int(name == "HUD.swift"),
                    "Caps Lock must only toggle from its controls")
        expect("retired layout conversion", text, forbidden=(
            "fixLayout", "LayoutRecovery", "LayoutDetector", "LayoutWeights", "RomajiDetector",
            "NativeTransport", "NativeClient", "socket(AF_UNIX,"))
    expect("retired IMK receiver", active, forbidden=(
        "NativeClient", "NativeTransport", "fixLayout", "socket(AF_UNIX,"))
    bridge = code(read(src / "Packages/OpenCCBridge/Sources/OpenCCBridge/OpenCCBridge.swift"))
    for converter in ("t2s", "s2t"):
        expect("nonempty conversion", bridge, "guardletresult=" + converter +
               "?.convert(string),!result.isEmptyelse{returnstring}returnresult")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: contract.py PATCHED_SOURCE")
    try:
        check(Path(sys.argv[1]).resolve())
    except (ValueError, OSError, KeyError, TypeError, plistlib.InvalidFileException) as error:
        raise SystemExit(f"guBopomofo source contract failed: {error}") from None
    print("Verified guBopomofo host and patched IME source contract")
