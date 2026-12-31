"""Fail before compiling if an upstream update undoes a guBopomofo integration."""
import json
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
        InputCaret.swift SettingsRoute.swift AboutPanel.swift PhraseHook.swift""", IME, source)
    expect("IME project", project, forbidden=("PreferencesWindowController.swift", "PreferencesView.swift",
                                             "PreferencesModel.swift", "add-phrase-hook.sh"))
    target_sources(code(read(ROOT / "KanaBopoA.xcodeproj/project.pbxproj")), "KanaBopoA", """
        App.swift Model.swift TypingPreferences.swift TypingSections.swift InputEngine.swift
        SmartCaret.swift GlobalShortcut.swift Settings.swift BundledInput.swift UpdatePackage.swift
        LayoutWeights.swift LayoutDetector.swift LayoutRecovery.swift NativeTransport.swift RomajiDetector.swift""", HOST, host)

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
    active = "\n".join(ime(name) for name in sorted(files)
                       if name.endswith((".swift", ".mm")) and (source / name).is_file())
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
    require(controller.endswith(typo), "TypoHighlight not integrated")
    expect("typo privacy", typo, "!secureInput()", "IsSecureEventInputEnabled()",
           'defaults.object(forKey:"HighlightTypos")as?Bool??true', "suggestion.isEmpty",
           "original.string.utf16", "marked?.addAttributes(", forbidden=("URLSession", "AXUIElement",
           "NSPasteboard", "insertText(", "replaceCharacters(", "NSLog(", "print("))

    settings = app("TypingPreferences")
    expect("host defaults", settings, 'read("Big5InputEnabled",false)', 'read("HighlightTypos",true)',
           'write("HighlightTypos",newValue)', 'read("AddPhraseHookEnabled",false)',
           'read("AddPhraseHookPath","")', 'appending(path:"KanaBopoA/Engine")',
           'read("UseCustomUserPhraseLocation",false)', "InputChoice.integratedDomain")
    expect("settings UI", app("TypingSections"), "$typing.highlightTypos", "$typing.big5InputEnabled",
           "$model.prefs.fixLayout", "model.onEngineCommand?(.systemReport)")
    expect("app", app("App"), "caret.start()", "hud.show()", "monitor.start()", "sendToEngine(",
           "BundledInput.prepare(host:host,directory:BundledInput.folder,importing:false)")
    expect("install", app("BundledInput"), "tryUpdatePackage.verifyCode(app,identifier:InputChoice.integratedDomain",
           "letnewBuild=tryverify(incoming)", "guardcurrent<newBuildelse", "RENAME_SWAP", "RENAME_EXCL")
    expect("updates", app("UpdatePackage"), "anchor apple generic", "source=Notarized Developer ID")
    expect("shortcuts", app("GlobalShortcut"), "[kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4].map",
           "modifiers:UInt32(kEventKeyModifierFnMask)")
    expect("host model", app("Model"), "self.performDirect(index+1)", "engine.direct(number)",
           '!IsSecureEventInputEnabled()', 'storage.set(fixLayout,forKey:"fixLayout")')
    assignments = [code(line) for line in read(host / "Model.swift").splitlines()
                   if re.match(r'^\s*(?:self\.)?fixLayout\s*=', line)]
    require(assignments == ['fixLayout=storage.bool(forKey:"fixLayout")'], "recovery opt-in default")
    expect("languages", app("InputEngine"), f'letintegratedDomain="{IME}"',
           'case2:target=sources.first{$0.id=="com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese"}',
           "case3,4:", "write?(number==4)")
    expect("protected fields", app("SmartCaret"), "kAXSecureTextFieldSubrole", "geometryOnly:true",
           "IsSecureEventInputEnabled()")
    expect("local classifier", app("LayoutDetector"), "LayoutWeights.json.utf8", "funcdetect(",
           "model.nn", forbidden=("URLSession", "NSPasteboard"))
    expect("recovery wiring", app("App"), "layoutRecovery=LayoutRecovery(model)", "layoutRecovery?.refresh()", "layoutRecovery?.stop()")
    recovery = app("LayoutRecovery")
    expect("recovery opt-in", recovery,
           "letactive=model.prefs.fixLayout&&model.onboard&&!model.inputBusyif!active||pid!=undoPID{dismiss()}",
           "guardactiveelse{events?.stop();events=nil", "guardtrusted,letpid,pid!=getpid(),letsource=english()",
           "model.prefs.fixLayout,!model.inputBusy,model.engine.isCurrent(source)else{return}",
           "guardself.model.engine.isCurrent(expected),self.model.prefs.fixLayoutelse{return}")
    # Check complete predicates and ordering, not only the presence of field
    # names. Protected editors must be rejected before querying text length.
    expect("recovery privacy", recovery,
           '->Bool{!protected&&[kAXTextFieldRole,kAXTextAreaRole].contains(role??"")'
           '&&(subrole==nil||subrole==""||subrole=="AXStandardTextField")}',
           "guard!IsSecureEventInputEnabled(),AXIsProcessTrusted(),"
           "NSWorkspace.shared.frontmostApplication?.processIdentifier==pidelse{returnnil}",
           'guardletkind=attributes([kAXRoleAttribute,kAXSubroleAttribute,"AXProtectedContent",'
           'kAXEnabledAttribute,"AXEditable"]),ordinary(kind[0]as?String,kind[1]as?String,kind[2]as?Bool==true),'
           'kind[3]as?Bool!=false,kind[4]as?Bool!=false,!IsSecureEventInputEnabled(),'
           'letvalues=attributes([kAXSelectedTextRangeAttribute,kAXNumberOfCharactersAttribute])',
           "kAXStringForRangeParameterizedAttribute", "AXUIElementIsAttributeSettable",
           "guardatEnd,length>0,length<=min(count,InsertionRun.maxLength)",
           "guardisWritable,matches(selection),text(span)==old,valid(),matches(selection),valid(),write(new)",
           "field.count==stagedEnd.location&&field.text(span)==old&&field.text(appended)==new",
           "guardletstaged=verifyAppend(),valid(),staged.isWritable,staged.matches(staged.selection),both(staged),valid()",
           'guardstaged.select(span),staged.matches(span),both(staged),valid(),staged.matches(span),valid(),staged.write("")',
           "final.count==end.location,final.selection==end,final.text(result)==new,valid()",
           "guardokelse{model.onFlash?",
           "!IsSecureEventInputEnabled()&&AXUIElementSetAttributeValue(element,kAXSelectedTextAttribute",
           "LayoutDetector.bundled()",
           "detector.detect(raw)", "model.engine.select(target.id)", "undoChange()", "field.atEnd",
           forbidden=("NSPasteboard", "kAXValueAttribute", "CGEvent.tapCreate", "NSEvent.addGlobalMonitor",
                      "URLSession", "NSLog(", "print("))
    transaction = recovery[recovery.find("funcreplace(_old:String"):recovery.find("enumRecoveredText:")]
    require(transaction.count("select(span)") == 1 and transaction.count('write("")') == 1
            and transaction.find("write(new)") < transaction.find("verifyAppend(),valid()")
            < transaction.find("staged.select(span)") < transaction.find('staged.write("")')
            < transaction.find("final.text(result)==new") and ".postToPid(" not in recovery,
            "recovery privacy: append and verify both ranges before removing the original")
    bridge = code(read(src / "Packages/OpenCCBridge/Sources/OpenCCBridge/OpenCCBridge.swift"))
    for converter in ("t2s", "s2t"):
        expect("nonempty conversion", bridge, "guardletresult=" + converter +
               "?.convert(string),!result.isEmptyelse{returnstring}returnresult")
    transport = app("NativeTransport")
    require(transport in controller, "authenticated IMK delivery: transport mismatch")
    expect("authenticated IMK delivery", transport, "LOCAL_PEERTOKEN", "SecCodeCheckValidity(",
           "trusted(fd,id:ime,pid:pid)", "trusted(fd,id:host)", "req.stamp>latest",
           "socket(AF_UNIX,SOCK_STREAM,0)", "SecCodeSignatureFlags.runtime.rawValue",
           forbidden=("AF_INET", "NSPasteboard", "URLSession", "NSLog(", "print("))
    expect("IMK edit checks", controller, "NativeClient.activate(self)", "NativeClient.deactivate(self)",
           "guardreq.valid,!IsSecureEventInputEnabled()", "client.bundleIdentifier()==id",
           "guardletprior=appended,prior.editor==req.editor", "selected==NSRange(location:req.start,length:req.length)",
           "client.insertText(req.text,replacementRange:NSRange(location:NSNotFound,length:NSNotFound))")
    expect("IMK unchanged only", recovery, "letignored=!native&&unchanged&&valid()",
           "guard!ok,ignored,case.zhuyin=match,target.isIntegrated,!target.isPlain,Self.idle(since:started)",
           "matches(value.isEmpty?span:selection)", "NativeTransport.send(", "guardokelse{model.onFlash?")
    expect("Japanese recovery", recovery, "RomajiDetector.detect(raw)", "match.target(in:model.engine)",
           'engine.sources.first{$0.id=="com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese"}',
           "showUndo(pid:pid,source:expected,label:label)", "model.engine.current?.id!=undoSource")
    expect("local romaji", app("RomajiDetector"), "funcdetect(",
           forbidden=("NSPasteboard", "URLSession", "NSLog(", "print("))
    payload = read(host / "LayoutWeights.swift").split('#"""', 1)
    require(len(payload) == 2 and '"""#' in payload[1], "Missing local model")
    weights = json.loads(payload[1].split('"""#', 1)[0])
    require(weights.get("vocab") and all(weights.get("nn", [])) and weights.get("nn"),
            "Empty layout model")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: contract.py PATCHED_SOURCE")
    try:
        check(Path(sys.argv[1]).resolve())
    except (ValueError, OSError, KeyError, TypeError, plistlib.InvalidFileException) as error:
        raise SystemExit(f"guBopomofo source contract failed: {error}") from None
    print("Verified guBopomofo host and patched IME source contract")
