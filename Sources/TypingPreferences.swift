import AppKit
import Carbon
import Combine

struct KeyboardLayoutOption: Identifiable, Hashable {
    let id: String
    let localizedName: String
}

/// Settings shared with the bundled McBopomofo 3.1.1 engine. Keep its key
/// names and raw values intact, including "ChooseCandidateUsingSpaceKey".
@MainActor
final class TypingPreferences: ObservableObject {
    @Published var error: String?
    @Published private(set) var basisKeyboardLayoutOptions: [KeyboardLayoutOption] = []

    static let suggestedCandidateKeys = ["123456789", "asdfghjkl", "asdfzxcvb"]
    private static let usLayout = "com.apple.keylayout.US"
    private static let defaultFolder = URL.applicationSupportDirectory.appending(path: "KanaBopoA/Engine").path
    private let domain: CFString
    private let isLive: Bool

    init(domain: String = InputChoice.integratedDomain) {
        self.domain = domain as CFString
        isLive = domain == InputChoice.integratedDomain
        refresh()
    }

    // The engine can change settings between edits. Read its latest values
    // and never populate defaults or save a snapshot of the whole domain.
    func refresh() {
        CFPreferencesAppSynchronize(domain)
        var layouts = isLive ? Self.asciiLayouts() : []
        let current = basisKeyboardLayout
        if !layouts.contains(where: { $0.id == current }) {
            layouts.append(.init(id: current, localizedName: current == Self.usLayout ? "U.S." : current))
        }
        basisKeyboardLayoutOptions = layouts
    }

    private func read<T>(_ key: String, _ fallback: T) -> T {
        CFPreferencesCopyAppValue(key as CFString, domain) as? T ?? fallback
    }

    private func write<T: Equatable>(_ key: String, _ value: T) {
        let name = key as CFString
        if error != nil { error = nil }
        guard CFPreferencesCopyAppValue(name, domain) as? T != value else { return }
        objectWillChange.send()
        CFPreferencesSetAppValue(name, value as AnyObject, domain)
        guard CFPreferencesAppSynchronize(domain),
              CFPreferencesCopyAppValue(name, domain) as? T == value else {
            error = "無法儲存注音設定，請再試一次。"
            return
        }
        guard isLive else { return }
        if key == "ChineseConversionEnabled" {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.jerming.KanaBopoA.engine.conversionChanged"),
                object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.jerming.KanaBopoA.engine.action"),
            object: "preferencesChanged", userInfo: nil, deliverImmediately: true)
    }

    private subscript(_ key: String, choices range: ClosedRange<Int>) -> Int {
        get {
            let value = read(key, 0)
            return range.contains(value) ? value : 0
        }
        set {
            guard range.contains(newValue) else {
                error = "這個選項不適用於內建注音。"
                return
            }
            write(key, newValue)
        }
    }

    // MARK: - Input menu

    var halfWidthPunctuationEnabled: Bool {
        get { read("HalfWidthPunctuationEnable", false) }
        set { write("HalfWidthPunctuationEnable", newValue) }
    }

    var associatedPhrasesEnabled: Bool {
        get { read("AssociatedPhrasesEnabled", false) }
        set { write("AssociatedPhrasesEnabled", newValue) }
    }

    var chineseConversionEnabled: Bool {
        get { read("ChineseConversionEnabled", false) }
        set { write("ChineseConversionEnabled", newValue) }
    }

    // MARK: - Keyboard and candidates

    // 0 Standard, 1 ETen, 2 Hsu, 3 ETen26, 4 Hanyu Pinyin, 5 IBM.
    var keyboardLayout: Int {
        get { self["KeyboardLayout", choices: 0...5] }
        set { self["KeyboardLayout", choices: 0...5] = newValue }
    }

    var basisKeyboardLayout: String {
        get { read("BasisKeyboardLayout", Self.usLayout) }
        set { write("BasisKeyboardLayout", newValue) }
    }

    var candidateKeys: String {
        get {
            let keys = read("CandidateKeys", "")
            return keys.isEmpty ? Self.suggestedCandidateKeys[0] : keys
        }
        set {
            let keys = newValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // Like the original combo box, an empty edit restores the saved keys.
            guard !keys.isEmpty else { error = nil; return }
            guard keys.canBeConverted(to: .ascii) else { error = "選字鍵只能使用 ASCII 字元。"; return }
            guard !keys.contains(" ") else { error = "選字鍵不能包含空格。"; return }
            guard (4...15).contains(keys.count) else { error = "請輸入 4 到 15 個選字鍵。"; return }
            guard Set(keys).count == keys.count else { error = "選字鍵不能重複。"; return }
            write("CandidateKeys", keys)
        }
    }

    var chooseCandidateUsingSpace: Bool {
        get { read("ChooseCandidateUsingSpaceKey", true) }
        set { write("ChooseCandidateUsingSpaceKey", newValue) }
    }

    var selectPhraseAfterCursorAsCandidate: Bool {
        get { read("SelectPhraseAfterCursorAsCandidate", false) }
        set { write("SelectPhraseAfterCursorAsCandidate", newValue) }
    }

    var moveCursorAfterSelectingCandidate: Bool {
        get { read("MoveCursorAfterSelectingCandidate", false) }
        set { write("MoveCursorAfterSelectingCandidate", newValue) }
    }

    // 0 disabled, 1 J/K, 2 H/L.
    var allowMovingCursorWhenChoosingCandidates: Int {
        get { self["AllowMovingCursorWhenChoosingCandidates", choices: 0...2] }
        set { self["AllowMovingCursorWhenChoosingCandidates", choices: 0...2] = newValue }
    }

    var useHorizontalCandidateList: Bool {
        get { read("UseHorizontalCandidateList", false) }
        set { write("UseHorizontalCandidateList", newValue) }
    }

    var candidateListTextSize: CGFloat {
        get { min(196, max(12, read("CandidateListTextSize", CGFloat(16)))) }
        set { write("CandidateListTextSize", min(196, max(12, newValue))) }
    }

    var candidateListTextSizeOptions: [CGFloat] {
        let sizes: [CGFloat] = [12, 14, 16, 18, 24, 32, 64, 96]
        let current = candidateListTextSize
        return sizes.contains(current) ? sizes : (sizes + [current]).sorted()
    }

    // 0 commit uppercase directly, 1 compose lowercase.
    var letterBehavior: Int {
        get { self["LetterBehavior", choices: 0...1] }
        set { self["LetterBehavior", choices: 0...1] = newValue }
    }

    var shiftEnterEnabled: Bool {
        get { read("ShiftEnterEnabled", true) }
        set { write("ShiftEnterEnabled", newValue) }
    }

    var escToCleanInputBuffer: Bool {
        get { read("EscToCleanInputBuffer", false) }
        set { write("EscToCleanInputBuffer", newValue) }
    }

    var beepUponInputError: Bool {
        get { read("BeepUponInputError", true) }
        set { write("BeepUponInputError", newValue) }
    }

    // MARK: - User phrases

    var useCustomUserPhraseLocation: Bool {
        get { read("UseCustomUserPhraseLocation", false) }
        set { write("UseCustomUserPhraseLocation", newValue) }
    }

    var customUserPhraseLocation: String {
        get {
            // Switching to a custom folder starts at the default location
            // without writing a second key or moving existing phrase files.
            let path = read("CustomUserPhraseLocation", "")
            return path.isEmpty && useCustomUserPhraseLocation ? Self.defaultFolder : path
        }
        set {
            let path = (newValue.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            if !path.isEmpty && !prepareFolder(path) { return }
            write("CustomUserPhraseLocation", path)
        }
    }

    var effectiveUserPhraseLocation: String {
        useCustomUserPhraseLocation ? customUserPhraseLocation : Self.defaultFolder
    }

    var customUserPhraseLocationText: String {
        useCustomUserPhraseLocation ? customUserPhraseLocation : ""
    }

    private func prepareFolder(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else {
            error = "請選擇詞庫資料夾或輸入完整路徑。"
            return false
        }
        guard isLive else { return true }
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            return true
        } catch {
            self.error = "無法使用詞庫資料夾。\(error.localizedDescription)"
            return false
        }
    }

    func chooseUserPhraseFolder() {
        guard isLive else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: effectiveUserPhraseLocation, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url { customUserPhraseLocation = url.path }
    }

    func openUserPhraseFolder() {
        guard isLive else { return }
        let path = effectiveUserPhraseLocation
        guard prepareFolder(path) else { return }
        error = NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
            ? nil : "無法在 Finder 中開啟詞庫資料夾。"
    }

    var addPhraseHookEnabled: Bool {
        get { read("AddPhraseHookEnabled", false) }
        set { write("AddPhraseHookEnabled", newValue) }
    }

    var addPhraseHookPath: String {
        get {
            let path = read("AddPhraseHookPath", "")
            return Self.validHookPath(path) ? path : ""
        }
        set {
            let path = (newValue as NSString).expandingTildeInPath
            guard path.isEmpty || Self.validHookPath(path) else {
                error = "請選擇腳本檔案或輸入有效的腳本路徑。"
                return
            }
            write("AddPhraseHookPath", path)
        }
    }

    private static func validHookPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.utf8.contains(0)
            && !(path as NSString).standardizingPath.lowercased().hasSuffix(".app/contents/resources/add-phrase-hook.sh")
    }

    var onDeviceAdvice: Bool {
        get { read("OnDeviceAdvice", true) }
        set { write("OnDeviceAdvice", newValue) }
    }

    var highlightTypos: Bool {
        get { read("HighlightTypos", true) }
        set { write("HighlightTypos", newValue) }
    }

    func chooseAddPhraseHook() {
        guard isLive else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url { addPhraseHookPath = url.path }
    }

    // MARK: - Advanced

    // 0 convert committed text, 1 convert the model and candidates too.
    var chineseConversionStyle: Int {
        get { self["ChineseConversionStyle", choices: 0...1] }
        set { self["ChineseConversionStyle", choices: 0...1] = newValue }
    }

    // 0 off, 1 Bopomofo, 2 HTML ruby, 3 Unicode Braille, 4 Pinyin, 5 ASCII Braille.
    var controlEnterOutput: Int {
        get { self["ControlEnterOutput", choices: 0...5] }
        set { self["ControlEnterOutput", choices: 0...5] = newValue }
    }

    var big5InputEnabled: Bool {
        get { read("Big5InputEnabled", false) }
        set { write("Big5InputEnabled", newValue) }
    }

    var repeatedPunctuationToSelectCandidateEnabled: Bool {
        get { read("RepeatedPunctuationToSelectCandidateEnabled", false) }
        set { write("RepeatedPunctuationToSelectCandidateEnabled", newValue) }
    }

    var showBopomofoFontAnnotationSupportItemInInputMenu: Bool {
        get { read("ShowBopomofoFontAnnotationSupportItemInInputMenu", false) }
        set { write("ShowBopomofoFontAnnotationSupportItemInInputMenu", newValue) }
    }

    private static func asciiLayouts() -> [KeyboardLayoutOption] {
        let filter: [String: Any] = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
            kTISPropertyInputSourceIsASCIICapable as String: true
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, true)?.takeRetainedValue()
        else { return [] }
        return (list as! [TISInputSource]).compactMap { source in
            func string(_ key: CFString) -> String? {
                guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
                return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
            }
            guard let id = string(kTISPropertyInputSourceID),
                  let name = string(kTISPropertyLocalizedName) else { return nil }
            return KeyboardLayoutOption(id: id, localizedName: name)
        }
    }
}
