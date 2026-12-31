import AppKit
import Carbon
import Darwin

/// The controller lives in Applications. macOS discovers the separate IMK service
/// only in an Input Methods directory. Never replace the upstream McBopomofo app.
enum BundledInput {
    static let filename = "KanaBopoAIME.app"
    static let engineName = "小古注音"
    static let installedBuildKey = "managedInputHostBuild"
    static let fm = FileManager.default
    static var library: URL { fm.urls(for: .libraryDirectory, in: .userDomainMask)[0] }
    static var folder: URL { library.appendingPathComponent("Input Methods", isDirectory: true) }
    static var destination: URL { folder.appendingPathComponent(filename, isDirectory: true) }
    static var hostBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    static var available: Bool { Bundle.main.url(forResource: "KanaBopoA-IME", withExtension: "zip") != nil }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    // The choices that affect typing are useful on the first switch. Do not
    // import executable hooks, untrusted paths, analytics or updater settings.
    static let preferenceKeys: Set<String> = [
        "KeyboardLayout", "BasisKeyboardLayout", "FunctionKeyKeyboardLayout",
        "FunctionKeyKeyboardLayoutOverrideIncludeShift", "CandidateListTextSize",
        "SelectPhraseAfterCursorAsCandidate", "MoveCursorAfterSelectingCandidate",
        "UseHorizontalCandidateList", "ChooseCandidateUsingSpaceKey", "ChineseConversionEnabled",
        "ChineseConversionStyle", "HalfWidthPunctuationEnable", "EscToCleanInputBuffer",
        "KeepReadingUponCompositionError", "CandidateTextFontName", "CandidateKeyLabelFontName",
        "CandidateKeys", "AllowMovingCursorWhenChoosingCandidates", "PhraseReplacementEnabled",
        "AssociatedPhrasesEnabled", "LetterBehavior", "ControlEnterOutput", "ShiftEnterEnabled",
        "RepeatedPunctuationToSelectCandidateEnabled", "SelectCandidateWithNumericKeypad",
        "BeepUponInputError", "EnableUserPhrasesInPlainBopomofo", "AllowChangingPriorTone"
    ]
    static let phraseFiles = ["data.txt", "data-plain-bpmf.txt", "exclude-phrases.txt",
                              "exclude-phrases-plain-bpmf.txt", "phrases-replacement.txt"]

    static func seedSettings(from old: String, into new: String) throws {
        for key in preferenceKeys {
            guard CFPreferencesCopyAppValue(key as CFString, new as CFString) == nil,
                let value = CFPreferencesCopyAppValue(key as CFString, old as CFString),
                value is NSNumber || value is String else { continue }
            CFPreferencesSetAppValue(key as CFString, value, new as CFString)
        }
        guard CFPreferencesAppSynchronize(new as CFString) else { throw Failure("無法儲存注音設定。") }
    }

    static func seedPhrases(from source: URL, into target: URL) throws {
        guard UpdatePackage.kind(source) == .typeDirectory,
            source.standardizedFileURL == source.resolvingSymlinksInPath().standardizedFileURL else { return }
        for name in phraseFiles {
            let original = source.appendingPathComponent(name)
            let copy = target.appendingPathComponent(name)
            guard UpdatePackage.kind(original) == .typeRegular, UpdatePackage.kind(copy) == nil else { continue }
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            guard target.standardizedFileURL == target.resolvingSymlinksInPath().standardizedFileURL,
                UpdatePackage.kind(target) == .typeDirectory else { throw Failure("詞庫位置無法使用。") }
            // A file created by a concurrent IME launch must win.
            try fm.copyItem(at: original, to: copy)
        }
    }

    private static func migrate() throws {
        let support = library.appendingPathComponent("Application Support", isDirectory: true)
        let custom = CFPreferencesCopyAppValue("UseCustomUserPhraseLocation" as CFString,
                                              InputChoice.mcDomain as CFString) as? Bool
        if custom != true {
            try seedPhrases(from: support.appendingPathComponent("McBopomofo", isDirectory: true),
                            into: support.appendingPathComponent("KanaBopoA/Engine", isDirectory: true))
        }
        try seedSettings(from: InputChoice.mcDomain, into: InputChoice.integratedDomain)
    }

    static func metadata(_ app: URL) throws -> [String: Any] {
        let file = app.appendingPathComponent("Contents/Info.plist")
        guard UpdatePackage.kind(app) == .typeDirectory, UpdatePackage.kind(file) == .typeRegular,
              let bytes = try? Data(contentsOf: file),
              let info = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
        else { throw Failure("無法確認注音元件的識別碼，已保留原檔。") }
        return info
    }

    @discardableResult
    static func verify(_ app: URL) throws -> Int {
        try UpdatePackage.checkContents(app)
        let info = try metadata(app)
        guard info["CFBundleIdentifier"] as? String == InputChoice.integratedDomain,
            info["CFBundleExecutable"] as? String == "KanaBopoAIME",
            info["CFBundlePackageType"] as? String == "APPL",
            info["TISInputSourceID"] as? String == InputChoice.integratedDomain,
            let value = info["CFBundleVersion"] as? String, let build = Int(value), build > 0
        else { throw Failure("注音元件識別碼或版本不符，已保留原檔。") }
        let exe = app.appendingPathComponent("Contents/MacOS/KanaBopoAIME")
        try UpdatePackage.verifyCode(app, identifier: InputChoice.integratedDomain, executable: exe, info: info)
        return build
    }

    enum Change { case added, updated, unchanged }

    // This function is synchronous and runs off the main thread. Verify the
    // containing signed bundle before expanding anything, then the IME itself.
    static func prepare(host: URL, directory: URL, importing: Bool) throws -> Change {
        let archive = host.appendingPathComponent("Contents/Resources/KanaBopoA-IME.zip")
        guard UpdatePackage.kind(archive) == .typeRegular else { throw Failure("此安裝檔缺少內建注音元件。") }
        #if !LOCAL_ENGINE_BUILD
        let hostInfo = try metadata(host)
        try UpdatePackage.verifyCode(host, identifier: "local.jerming.TypeSwitchMini",
                                     executable: host.appendingPathComponent("Contents/MacOS/あㄅA 輸入切換"),
                                     info: hostInfo)
        #endif
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        guard UpdatePackage.kind(directory) == .typeDirectory else { throw Failure("無法確認輸入法目錄。") }
        let staging = try UpdatePackage.privateDirectory(in: directory)
        defer { try? fm.removeItem(at: staging) }
        try UpdatePackage.run("/usr/bin/ditto", ["-x", "-k", archive.path, staging.path],
                              failure: "無法解開內建注音元件。")
        let incoming = staging.appendingPathComponent(filename, isDirectory: true)
        let installed = directory.appendingPathComponent(filename, isDirectory: true)
        let newBuild = try verify(incoming)
        if UpdatePackage.kind(installed) != nil {
            let current = try verify(installed)
            guard current < newBuild else { return .unchanged }
            #if LOCAL_ENGINE_BUILD
            throw Failure("本機開發版無法覆蓋已安裝的注音元件。")
            #else
            // Both bundles are signed by the same team. Atomic swap keeps the
            // old engine usable until the new one has passed every check.
            guard renamex_np(incoming.path, installed.path, UInt32(RENAME_SWAP)) == 0
            else { throw Failure("無法更新注音元件，已保留原檔。") }
            return .updated
            #endif
        }
        if importing { try migrate() }
        guard renamex_np(incoming.path, installed.path, UInt32(RENAME_EXCL)) == 0
        else { throw Failure("無法安裝注音元件，請確認輸入法目錄權限。") }
        return .added
    }

    enum LaunchAction: Equatable { case install, update, none }

    static func action(prior: String?, build: String, present: Bool, offered: Bool) -> LaunchAction {
        if prior == nil && !offered && !present { return .install }
        if present && prior != build { return .update }
        return .none
    }

    static let waitingForIndex = "inputIndexDeferred"
    static let awaitingActivation = "awaitingInputActivation"

    static func needsActivation(prior: String?, enabled: Bool, awaiting: Bool) -> Bool {
        guard !enabled, let build = prior.flatMap(Int.init) else { return false }
        // Build 16 is the first release that remembered pending system approval.
        return build <= 15 || (build == 16 && awaiting)
    }

    // A mode may be enabled in TIS but missing from the sources AppKit
    // offers editors. An empty/unsupported snapshot is not evidence of removal.
    enum Availability: Equatable { case disabled, unknown, missing, available }

    static func availability(standard: InputChoice?, editorIDs: [String]?) -> Availability {
        guard let standard, standard.isIntegrated, !standard.isPlain else { return .disabled }
        guard let editorIDs, !editorIDs.isEmpty else { return .unknown }
        return editorIDs.contains(standard.id) ? .available : .missing
    }

    @MainActor static func availability(in engine: InputEngine) -> Availability {
        engine.refresh()
        guard let standard = engine.sources.first(where: { $0.isIntegrated && !$0.isPlain }) else {
            return .disabled
        }
        // Never activate the context, read a user's text or change the current source.
        let editor = NSTextView(frame: .zero)
        return availability(standard: standard, editorIDs: editor.inputContext?.keyboardInputSources)
    }

    // Only repair a persistent disagreement. Consent may be withdrawn or a
    // keyboard may be removed while the two source lists are settling.
    @MainActor static func needsRepair(
        read: () -> Availability,
        pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(750)) }
    ) async throws -> Bool {
        guard read() == .missing else { return false }
        try await pause()
        return read() == .missing
    }

    // Called for setup, explicit repair, or a confirmed discrepancy. Like
    // McBopomofo's installer, ask once even if the parent claims to be enabled.
    @MainActor static func activate(
        request: () throws -> Void,
        enableMode: () throws -> Bool,
        ready: () -> Bool,
        pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(500)) }
    ) async throws -> Bool {
        try request()
        var requestedMode = false
        for _ in 0..<120 {
            if !requestedMode { requestedMode = try enableMode() }
            if requestedMode && ready() { return true }
            try await pause()
        }
        return false
    }

    @MainActor private static func source(mode: Bool) -> TISInputSource? {
        let domain = InputChoice.integratedDomain
        let key: CFString = mode ? kTISPropertyInputModeID : kTISPropertyInputSourceID
        let filter = [key as String: mode ? domain + ".Bopomofo" : domain]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, true)?.takeRetainedValue()
        else { return nil }
        return (list as! [TISInputSource]).first { item in
            guard let ptr = TISGetInputSourceProperty(item, kTISPropertyBundleID) else { return false }
            return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String == domain
        }
    }

    private static func enabled(_ item: TISInputSource) -> Bool {
        guard let ptr = TISGetInputSourceProperty(item, kTISPropertyInputSourceIsEnabled) else { return false }
        return Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue() == kCFBooleanTrue
    }

    @MainActor static func register(refresh: Bool = false) throws {
        if refresh || source(mode: false) == nil {
            let status = TISRegisterInputSource(destination as CFURL)
            guard status == noErr else { throw Failure("macOS 無法登記小古注音（\(status)）。") }
        }
        guard source(mode: false) != nil else { throw Failure("macOS 尚未列出小古注音。") }
    }

    @MainActor static func requestParent() throws {
        guard let parent = source(mode: false) else { throw Failure("macOS 尚未列出小古注音。") }
        let status = TISEnableInputSource(parent)
        guard status == noErr else { throw Failure("macOS 未啟用小古注音（\(status)）。") }
    }

    // Parent activation is asynchronous. Always query a fresh TIS snapshot
    // after consent, and never request the child before the parent is live.
    @MainActor static func enableModeIfApproved() throws -> Bool {
        guard let parent = source(mode: false), enabled(parent) else { return false }
        guard let standard = source(mode: true) else { throw Failure("macOS 尚未列出一般注音模式。") }
        if !enabled(standard) {
            let status = TISEnableInputSource(standard)
            guard status == noErr else { throw Failure("macOS 未啟用一般注音模式（\(status)）。") }
        }
        return true
    }
}
