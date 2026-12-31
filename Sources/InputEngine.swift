import AppKit
import Carbon

struct InputChoice: Equatable {
    let id: String
    let name: String
    let symbol: String

    // A TIS selection ID sometimes contains the product name twice. Use it
    // verbatim for selection, and the bundle/mode properties for routing.
    var bundleID: String?
    var modeID: String?

    static let mcDomain = "org.openvanilla.inputmethod.McBopomofo"
    static let integratedDomain = "local.jerming.inputmethod.KanaBopoA"

    private static func domain(for id: String) -> String? {
        [integratedDomain, mcDomain].first { id == $0 || id.hasPrefix($0 + ".") }
    }

    var conversionDomain: String? {
        if let bundleID, !bundleID.isEmpty {
            return bundleID == Self.integratedDomain || bundleID == Self.mcDomain ? bundleID : nil
        }
        return modeID.flatMap(Self.domain(for:)) ?? Self.domain(for: id)
    }

    var isIntegrated: Bool { conversionDomain == Self.integratedDomain }

    // macOS can report an enabled, selectable mode while its parent input
    // method is still disabled. Selecting such a mode returns paramErr.
    func usable(in enabledMethods: Set<String>) -> Bool {
        !isIntegrated || enabledMethods.contains(Self.integratedDomain)
    }
    var isMcBopomofo: Bool { conversionDomain != nil }
    var isPlain: Bool { isMcBopomofo && (modeID ?? id).hasSuffix(".PlainBopomofo") }

    static func symbol(for id: String, language: String? = nil) -> String {
        if domain(for: id) != nil { return "注" }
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

    struct Conversion {
        let read: () -> Bool?
        let write: ((Bool) -> Bool)?
    }

    struct Backend {
        var enabledSources: () -> [InputChoice]
        var currentID: () -> String?
        var select: (String) -> Bool
        var readSimplified: () -> Bool?
        var setSimplified: ((Bool) -> Bool)? = nil
        var integrated: Conversion? = nil
        var conversionNotification: Notification.Name? = nil

        // Never fall through to the standalone preferences for a missing
        // integrated engine. The two installations have independent state.
        func conversion(for source: InputChoice) -> Conversion? {
            guard source.isMcBopomofo else { return nil }
            if source.isIntegrated { return integrated }
            return Conversion(read: readSimplified, write: setSimplified)
        }
    }

    private let backend: Backend
    private var started = false
    private var sleeping = false
    private var active: Bool { started && !sleeping }
    private var timer: Timer?
    private var pendingUpdate: DispatchWorkItem?
    private let reader = DispatchQueue(label: "InputEngine.preferences", qos: .utility)
    private var readNumber = 0
    private var displayedDomain: String?
    private(set) var conversionEnabled = false
    private(set) var conversionTarget: InputChoice?
    var hasIntegrated: Bool { conversionTarget?.isIntegrated == true }
    var canUseConversion: Bool { conversionEnabled && conversionTarget != nil }
    var canDirectConversion: Bool {
        guard conversionEnabled, let target = conversionTarget else { return false }
        return target.isIntegrated ? backend.integrated != nil : simplified != nil
    }

    // While typing in a manually selected standalone IME the badge must
    // describe that IME. Elsewhere show the mode Fn+3/4 will control.
    private var displayedSource: InputChoice? { isMcBopomofo ? current : conversionTarget }

    // Keep the full TIS list for tracking external selections. Both the
    // menu and the quick cycle use the same entry for all McBopomofo modes.
    var menuSources: [InputChoice] {
        guard let target = conversionTarget, target.isIntegrated else { return sources }
        var included = false
        return sources.compactMap { source in
            guard source.isMcBopomofo else { return source }
            guard !included else { return nil }
            included = true
            return target
        }
    }

    var cyclingSources: [InputChoice] { menuSources }
    var menuSelectionID: String? { menuID(for: current?.id) }

    private func menuID(for id: String?) -> String? {
        if hasIntegrated, sources.contains(where: { $0.id == id && $0.isMcBopomofo }) {
            return conversionTarget?.id
        }
        return id
    }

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
                readSimplified: { InputEngine.readConversion(domain: InputChoice.mcDomain) },
                setSimplified: { InputEngine.writeConversion($0, domain: InputChoice.mcDomain) },
                integrated: Conversion(
                    read: { InputEngine.readConversion(domain: InputChoice.integratedDomain, initial: false) },
                    write: { InputEngine.writeConversion($0, domain: InputChoice.integratedDomain, create: true) }
                ),
                conversionNotification: Notification.Name("com.jerming.KanaBopoA.engine.conversionChanged")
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
        if let name = backend.conversionNotification {
            center.addObserver(self, selector: #selector(conversionChanged), name: name,
                               object: nil, suspensionBehavior: .deliverImmediately)
        }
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
        if previous != sources {
            let integrated = sources.filter(\.isIntegrated)
            let candidates = integrated.isEmpty ? sources.filter(\.isMcBopomofo) : integrated
            conversionTarget = candidates.first { !$0.isPlain } ?? candidates.first
        }
        updateSelection(listChanged: previous != sources, refreshMode: true)
    }

    @objc private func sourcesChanged(_ note: Notification) { refresh() }

    // A notification is only a hint to read our own preference again. Never
    // trust a sender to supply a mode, change a setting or switch an IME.
    @objc private func conversionChanged(_ note: Notification) {
        guard active, conversionEnabled, displayedSource?.isIntegrated == true else { return }
        readMode()
    }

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

    struct BooleanPreference {
        let domain: String
        let key: String

        func read(initial: Bool? = nil) -> Bool? {
            guard let value = CFPreferencesCopyAppValue(key as CFString, domain as CFString) else {
                return initial
            }
            return value as? Bool
        }

        func write(_ desired: Bool, create: Bool = false) -> Bool {
            let app = domain as CFString
            let name = key as CFString
            if let value = CFPreferencesCopyAppValue(name, app) {
                guard let original = value as? Bool else { return false }
                if original == desired { return true }
            } else if !create { return false }
            CFPreferencesSetAppValue(name, desired ? kCFBooleanTrue : kCFBooleanFalse, app)
            guard CFPreferencesAppSynchronize(app) else { return false }
            return read() == desired
        }

        func toggle() -> Bool {
            guard let previous = read(initial: false) else { return false }
            return write(!previous, create: true)
        }
    }

    // 3.1.1 reads ChineseConversionEnabled from UserDefaults at commit.
    // Only Fn+3/4 and a click on the conversion button write this preference.
    static func readConversion(domain: String, initial: Bool? = nil) -> Bool? {
        BooleanPreference(domain: domain, key: conversionKey).read(initial: initial)
    }

    static func writeConversion(_ desired: Bool, domain: String, create: Bool = false) -> Bool {
        BooleanPreference(domain: domain, key: conversionKey).write(desired, create: create)
    }

    enum EngineOption: String {
        case halfWidth = "HalfWidthPunctuationEnable"
        case associated = "AssociatedPhrasesEnabled"

        var preference: BooleanPreference {
            BooleanPreference(domain: InputChoice.integratedDomain, key: rawValue)
        }
    }

    static func enabled(_ option: EngineOption) -> Bool {
        option.preference.read() ?? false
    }

    @discardableResult static func toggle(_ option: EngineOption) -> Bool {
        guard option.preference.toggle() else { return false }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.jerming.KanaBopoA.engine.action"), object: "syncSettings",
            userInfo: nil, deliverImmediately: true)
        return true
    }

    enum DirectResult: Equatable { case ok, unavailable, refused, modeUnavailable }

    func toggleConversion() -> DirectResult {
        guard active else { return .refused }
        guard conversionEnabled, let target = conversionTarget else { return .unavailable }
        // Invert the visible live mode, even during rapid clicks.
        // Only direct() writes, and always to the chosen conversion target.
        let currentID = backend.currentID()
        let legacy = sources.first { $0.id == currentID && $0.isMcBopomofo && !$0.isIntegrated }
        let displayed = target.isIntegrated && legacy != nil ? backend.readSimplified() : nil
        guard let actual = displayed ?? backend.conversion(for: target)?.read() else {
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
            target = conversionTarget
        default: return .unavailable
        }
        guard let target else { return .unavailable }
        if backend.currentID() != target.id, !select(target.id) { return .refused }
        updateSelection()
        guard current?.id == target.id else { return .refused }
        guard number >= 3 else { return .ok }
        // The source must already be active, or failed selections would change a dormant mode.
        let success = backend.conversion(for: target)?.write?(number == 4) == true
        if success, target.isIntegrated, let name = backend.conversionNotification {
            DistributedNotificationCenter.default().postNotificationName(
                name, object: nil, userInfo: nil, deliverImmediately: true)
        }
        readMode()
        return success ? .ok : .modeUnavailable
    }

    private func updateSelection(listChanged: Bool = false, refreshMode: Bool = false) {
        let id = backend.currentID()
        let actual = sources.first { $0.id == id }
        let changed = listChanged || actual != current
        current = actual
        if refreshMode || (changed && (isMcBopomofo || displayedDomain != displayedSource?.conversionDomain)) {
            readMode()
        }
        if changed { onChange?() }
    }

    func isCurrent(_ id: String) -> Bool { active && backend.currentID() == id }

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
        guard active else { return false }
        let id = menuID(for: backend.currentID())
        guard let next = Self.nextID(in: cyclingSources, after: id) else { return false }
        return select(next)
    }

    private func readMode() {
        guard active else { return }
        readNumber &+= 1
        guard canUseConversion, let source = displayedSource,
            let conversion = backend.conversion(for: source) else {
            if simplified != nil {
                simplified = nil
                onChange?()
            }
            return
        }
        // Do not show the previous engine's state while this lookup is pending.
        if displayedDomain != source.conversionDomain {
            simplified = nil
            displayedDomain = source.conversionDomain
        }
        let number = readNumber
        let read = conversion.read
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
        let sources = list as! [TISInputSource]
        let enabledMethods = Set(sources.compactMap { source -> String? in
            guard property(source, kTISPropertyInputSourceIsEnabled) as? Bool == true,
                  property(source, kTISPropertyInputModeID) == nil
            else { return nil }
            return property(source, kTISPropertyInputSourceID) as? String
        })
        var choices: [InputChoice] = []
        handles.removeAll(keepingCapacity: true)
        for source in sources {
            guard
                property(source, kTISPropertyInputSourceCategory) as? String == kTISCategoryKeyboardInputSource
                    as String,
                property(source, kTISPropertyInputSourceIsSelectCapable) as? Bool == true,
                let id = property(source, kTISPropertyInputSourceID) as? String, handles[id] == nil
            else { continue }
            let name = property(source, kTISPropertyLocalizedName) as? String ?? id
            let language = (property(source, kTISPropertyInputSourceLanguages) as? [String])?.first
            let bundle = property(source, kTISPropertyBundleID) as? String
            let mode = property(source, kTISPropertyInputModeID) as? String
            let choice = InputChoice(id: id, name: name, symbol: InputChoice.symbol(for: id, language: language),
                                     bundleID: bundle, modeID: mode)
            guard choice.usable(in: enabledMethods) else { continue }
            handles[id] = source
            choices.append(choice)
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
