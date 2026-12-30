import AppKit
import Carbon

struct InputChoice: Equatable {
    let id: String
    let name: String
    let symbol: String

    static let mcDomain = "org.openvanilla.inputmethod.McBopomofo"

    private static func isMcID(_ id: String) -> Bool {
        id == mcDomain || id.hasPrefix(mcDomain + ".")
    }

    var isMcBopomofo: Bool { Self.isMcID(id) }

    static func symbol(for id: String, language: String? = nil) -> String {
        if isMcID(id) { return "注" }
        let key = id.lowercased()
        if key.contains("kotoeri") || key.contains("japanese") { return "日" }
        if key.contains("zhuyin") || key.contains("bopomofo") { return "注" }
        if key.contains("pinyin") || key.contains("itabc") { return "拼" }
        if key.contains("cangjie") { return "倉" }
        if key.contains(".tcim.") || key.contains(".scim.") { return "中" }
        if ["com.apple.keylayout.us", "com.apple.keylayout.abc", "com.apple.keylayout.british"].contains(key) {
            return "英"
        }
        let lang = language?.lowercased().split(separator: "-").first.map(String.init) ?? ""
        switch lang {
        case "en": return "英"
        case "ja": return "日"
        case "zh", "yue": return "中"
        case "ko": return "韓"
        default:
            let fallback = lang.isEmpty ? String(id.split(separator: ".").last ?? "") : lang
            return fallback.isEmpty ? "?" : String(fallback.prefix(2)).uppercased()
        }
    }
}

/// The UI and Carbon operations run on the main thread. Only the read-only
/// preference lookup is performed off the main thread.
final class InputEngine: NSObject {
    var onChange: (() -> Void)?
    private(set) var sources: [InputChoice] = []
    private(set) var current: InputChoice?
    private(set) var simplified: Bool?
    var isMcBopomofo: Bool { current?.isMcBopomofo == true }

    struct Backend {
        var enabledSources: () -> [InputChoice]
        var currentID: () -> String?
        var select: (String) -> Bool
        var readSimplified: () -> Bool?
        var setSimplified: ((Bool) -> Bool)? = nil
    }

    private let backend: Backend
    private var started = false
    private var sleeping = false
    private var active: Bool { started && !sleeping }
    private var timer: Timer?
    private var pendingUpdate: DispatchWorkItem?
    private let reader = DispatchQueue(label: "InputEngine.preferences", qos: .utility)
    private var readNumber = 0
    private(set) var conversionEnabled = false
    var canUseConversion: Bool { conversionEnabled && sources.contains(where: { $0.isMcBopomofo }) }

    func enableConversion(_ enabled: Bool) {
        guard conversionEnabled != enabled else { return }
        conversionEnabled = enabled
        readMode()
    }

    static let conversionKey = "ChineseConversionEnabled"

    override convenience init() {
        let tis = SystemInputSources()
        self.init(
            backend: Backend(
                enabledSources: tis.enabledSources,
                currentID: tis.currentID,
                select: tis.select,
                readSimplified: {
                    // No default when unavailable: an unreadable preference does not imply 繁.
                    let value = CFPreferencesCopyAppValue(
                        InputEngine.conversionKey as CFString, InputChoice.mcDomain as CFString
                    )
                    return value as? Bool
                },
                setSimplified: { value in
                    InputEngine.writeConversion(value, domain: InputChoice.mcDomain)
                }
            ))
    }

    init(backend: Backend) {
        self.backend = backend
        super.init()
    }

    deinit { stop() }

    func start() {
        guard !started else { return }
        started = true
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            self, selector: #selector(sourceChanged),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(
            self, selector: #selector(sourcesChanged),
            name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(
            self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        resumeUpdates()
    }

    func stop() {
        guard started else { return }
        started = false
        sleeping = false
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        pauseUpdates()
    }

    @objc private func willSleep(_ note: Notification) {
        sleeping = true
        pauseUpdates()
    }

    @objc private func didWake(_ note: Notification) {
        guard started, sleeping else { return }
        sleeping = false
        resumeUpdates()
    }

    private func pauseUpdates() {
        readNumber &+= 1
        pendingUpdate?.cancel()
        pendingUpdate = nil
        timer?.invalidate()
        timer = nil
    }

    private func resumeUpdates() {
        // Refresh using public APIs. No shared files or filesystem monitoring.
        let fallback = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.active else { return }
            self.updateSelection(refreshMode: true)
        }
        fallback.tolerance = 0.20
        timer = fallback
        RunLoop.main.add(fallback, forMode: .common)
        refresh()
    }

    /// Explicit refresh also updates cached Carbon handles after settings changes.
    func refresh() {
        guard active else { return }
        let previous = sources
        sources = backend.enabledSources()
        updateSelection(listChanged: previous != sources, refreshMode: true)
    }

    @objc private func sourcesChanged(_ note: Notification) { refresh() }

    @objc private func sourceChanged(_ note: Notification) {
        guard active, pendingUpdate == nil else { return }
        // Switching modes can generate several identical notifications in a frame.
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.active else { return }
            self.pendingUpdate = nil
            self.updateSelection()
        }
        pendingUpdate = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(12), execute: item)
    }

    // 3.1.1 reads ChineseConversionEnabled from UserDefaults at commit.
    // Only Fn+3/4 and a click on the conversion button write this preference.
    static func writeConversion(_ desired: Bool, domain: String) -> Bool {
        let app = domain as CFString
        let key = conversionKey as CFString
        guard let original = CFPreferencesCopyAppValue(key, app) as? Bool else { return false }
        if original == desired { return true }
        CFPreferencesSetAppValue(key, desired ? kCFBooleanTrue : kCFBooleanFalse, app)
        guard CFPreferencesAppSynchronize(app) else { return false }
        return CFPreferencesCopyAppValue(key, app) as? Bool == desired
    }

    enum DirectResult: Equatable { case ok, unavailable, refused, modeUnavailable }

    func toggleConversion() -> DirectResult {
        guard active else { return .refused }
        guard canUseConversion else { return .unavailable }
        // Preference notifications can trail a second click or a hardware shortcut.
        guard let actual = backend.readSimplified() else {
            readMode()
            return .modeUnavailable
        }
        return direct(actual ? 3 : 4)
    }

    func direct(_ number: Int) -> DirectResult {
        guard active else { return .refused }
        let target: InputChoice?
        switch number {
        case 1:
            target =
                sources.first { $0.id == "com.apple.keylayout.US" }
                ?? sources.first { $0.id == "com.apple.keylayout.ABC" }
                ?? sources.first { $0.symbol == "英" }
        case 2:
            target =
                sources.first { $0.id == "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese" }
                ?? sources.first { $0.symbol == "日" }
        case 3, 4:
            guard canUseConversion else { return .unavailable }
            target =
                sources.first { $0.isMcBopomofo && !$0.id.contains("PlainBopomofo") }
                ?? sources.first { $0.isMcBopomofo }
        default: return .unavailable
        }
        guard let target else { return .unavailable }
        if backend.currentID() != target.id, !select(target.id) { return .refused }
        updateSelection()
        guard current?.id == target.id else { return .refused }
        guard number >= 3 else { return .ok }
        // The source must already be active, or failed selections would change a dormant mode.
        let success = backend.setSimplified?(number == 4) == true
        readMode()
        return success ? .ok : .modeUnavailable
    }

    private func updateSelection(listChanged: Bool = false, refreshMode: Bool = false) {
        let id = backend.currentID()
        let actual = sources.first { $0.id == id }
        let changed = listChanged || actual != current
        current = actual
        if refreshMode || (changed && isMcBopomofo) { readMode() }
        if changed { onChange?() }
    }

    /// Prefer observed selection over the requested ID if macOS rejected a change.
    @discardableResult func select(_ id: String) -> Bool {
        guard active, sources.contains(where: { $0.id == id }) else { return false }
        let ok = backend.select(id)
        if ok {
            updateSelection()
            if current?.id != id {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                    guard let self, self.active else { return }
                    self.updateSelection()
                }
            }
        } else {
            refresh()
        }
        return ok
    }

    static func nextID(in sources: [InputChoice], after id: String?) -> String? {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return sources.first?.id }
        return sources[(index + 1) % sources.count].id
    }

    @discardableResult func next() -> Bool {
        guard active, let id = Self.nextID(in: sources, after: backend.currentID()) else { return false }
        return select(id)
    }

    private func readMode() {
        guard active else { return }
        readNumber &+= 1
        guard canUseConversion else {
            if simplified != nil {
                simplified = nil
                onChange?()
            }
            return
        }
        let number = readNumber
        let read = backend.readSimplified
        reader.async { [weak self] in
            let mode = read()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active, self.canUseConversion, self.readNumber == number,
                    self.simplified != mode
                else { return }
                self.simplified = mode
                self.onChange?()
            }
        }
    }
}

private final class SystemInputSources {
    private var handles: [String: TISInputSource] = [:]

    private func property(_ source: TISInputSource, _ key: CFString) -> AnyObject? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
    }

    func enabledSources() -> [InputChoice] {
        guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() else { return [] }
        var choices: [InputChoice] = []
        handles.removeAll(keepingCapacity: true)
        for index in 0..<CFArrayGetCount(list) {
            guard let ptr = CFArrayGetValueAtIndex(list, index) else { continue }
            let source = Unmanaged<TISInputSource>.fromOpaque(ptr).takeUnretainedValue()
            guard
                property(source, kTISPropertyInputSourceCategory) as? String == kTISCategoryKeyboardInputSource
                    as String,
                property(source, kTISPropertyInputSourceIsSelectCapable) as? Bool == true,
                let id = property(source, kTISPropertyInputSourceID) as? String, handles[id] == nil
            else { continue }
            handles[id] = source
            let name = property(source, kTISPropertyLocalizedName) as? String ?? id
            let language = (property(source, kTISPropertyInputSourceLanguages) as? [String])?.first
            choices.append(
                InputChoice(id: id, name: name, symbol: InputChoice.symbol(for: id, language: language)))
        }
        return choices
    }

    func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return property(source, kTISPropertyInputSourceID) as? String
    }

    func select(_ id: String) -> Bool {
        guard let source = handles[id] else { return false }
        return TISSelectInputSource(source) == noErr
    }
}
