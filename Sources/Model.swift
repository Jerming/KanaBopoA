import AppKit
import Carbon
import Combine
import ServiceManagement

enum Theme: Int, CaseIterable {
    case night, paper, system
    var label: String { ["深色", "淺色", "跟隨系統"][rawValue] }
    func dark(in appearance: NSAppearance) -> Bool {
        self == .night || (self == .system && appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }
}
struct BadgeInfo: Equatable {
    var letter: String
    var name: String
    var simplified: Bool?
    var isBopomofo: Bool
    var usesNativeCaret: Bool
    var capsLock = false
    var conversion: String { simplified.map { $0 ? "简" : "繁" } ?? "⋯" }
    var modeName: String { simplified.map { $0 ? "簡體" : "繁體" } ?? "狀態未知" }
    var accessibility: String {
        let state = simplified == nil ? "\(name)，繁簡設定" : "\(name)，\(modeName)"
        return capsLock ? state + "，Caps Lock 已開啟" : state
    }
    init(_ choice: InputChoice?, _ simplified: Bool?) {
        let glyph = choice?.symbol ?? "–"
        usesNativeCaret = choice?.isIntegrated == true
        isBopomofo = choice?.isMcBopomofo ?? false
        self.simplified = simplified
        letter = isBopomofo ? "ㄅ" : glyph == "英" ? "A" : (glyph == "日" ? "あ" : glyph)
        name = choice?.name ?? "尚無輸入來源"
        if isBopomofo {
            if choice?.isIntegrated == true {
                name = choice?.isPlain == true ? "小古傳統注音" : BundledInput.engineName
            } else {
                name = choice?.isPlain == true ? "傳統注音" : "小麥注音"
            }
        } else if letter == "A" {
            name = "英文"
        } else if letter == "あ" {
            name = "日文"
        }
    }
}

struct Preferences {
    var theme: Theme
    var sizeIndex: Int
    var opacity: Double
    var locked: Bool
    var mcIntegration: Bool
    var smartCaret: Bool
    var showHUD: Bool
    var directKeys: Bool
    var clickSwitch: Bool
    var shortcut: Shortcut?
    var scale: CGFloat { [0.84, 1.0, 1.24][sizeIndex] }
    init(_ storage: UserDefaults) {
        theme = Theme(rawValue: storage.integer(forKey: "theme")) ?? .night
        sizeIndex = min(2, max(0, storage.object(forKey: "size") as? Int ?? 1))
        opacity = min(1, max(0.45, storage.object(forKey: "opacity") as? Double ?? 0.97))
        locked = storage.bool(forKey: "locked")
        // Builds before 1.3 always integrated McBopomofo when this setting existed.
        let upgraded = ["smartCaret", "directKeys", "clickSwitch", "origin"].contains {
            storage.object(forKey: $0) != nil
        }
        mcIntegration = storage.object(forKey: "mcIntegration") as? Bool ?? upgraded
        smartCaret = storage.object(forKey: "smartCaret") as? Bool ?? true
        showHUD = storage.object(forKey: "showHUD") as? Bool ?? true
        directKeys = storage.object(forKey: "directKeys") as? Bool ?? true
        clickSwitch = storage.object(forKey: "clickSwitch") as? Bool ?? true
        if let data = storage.data(forKey: "shortcut") {
            shortcut = try? JSONDecoder().decode(Shortcut.self, from: data)
        }
    }
    func save(to storage: UserDefaults) {
        storage.set(theme.rawValue, forKey: "theme")
        storage.set(sizeIndex, forKey: "size")
        storage.set(opacity, forKey: "opacity")
        storage.set(locked, forKey: "locked")
        storage.set(smartCaret, forKey:"smartCaret")
        storage.set(showHUD, forKey:"showHUD")
        storage.set(mcIntegration, forKey: "mcIntegration")
        storage.set(directKeys, forKey: "directKeys")
        storage.set(clickSwitch, forKey: "clickSwitch")
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            storage.set(data, forKey: "shortcut")
        } else {
            storage.removeObject(forKey: "shortcut")
        }
    }
}

enum EngineCommand: String {
    case userPhrases, excludedPhrases, reloadPhrases, systemReport, about
}

final class AppModel: ObservableObject {
    let storage: UserDefaults
    let engine: InputEngine
    private let hotKey = GlobalShortcut()
    @Published var prefs: Preferences {
        didSet {
            prefs.save(to: storage)
            if !testing && (oldValue.smartCaret != prefs.smartCaret ||
                oldValue.showHUD != prefs.showHUD || oldValue.locked != prefs.locked) {
                storage.synchronize()
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("com.jerming.KanaBopoA.engine.action"), object: "syncSettings",
                    userInfo: nil, deliverImmediately: true)
            }
            onAppearance?()
        }
    }
    @Published private(set) var info = BadgeInfo(nil, nil)
    @Published private(set) var login = false
    @Published var settingsPage = SettingsPage.general
    @Published var caretTrusted = false
    @Published var updateStatus: String?
    @Published var autoCheckUpdates: Bool
    @Published var updateNotifications: Bool {
        didSet {
            storage.set(updateNotifications, forKey: "updateNotifications")
            onReleaseChanged?()
        }
    }
    @Published var isUpToDate = false
    @Published var availableUpdateVersion: String? {
        didSet { onReleaseChanged?() }
    }
    var onReleaseChanged: (() -> Void)?
    var onAutoCheck: ((Bool) -> Void)?
    var updateLabel: String {
        if let updateStatus { return updateStatus }
        if let availableUpdateVersion { return "更新至 " + availableUpdateVersion + "…" }
        return isUpToDate ? "當下最新" : "檢查更新…"
    }
    var updateIcon: String {
        if availableUpdateVersion != nil { return "arrow.down.circle.fill" }
        return isUpToDate ? "checkmark.circle" : "arrow.triangle.2.circlepath"
    }
    @Published var inputBusy = false
    @Published var awaitingConsent = false
    @Published var inputNotice: String?
    @Published private(set) var onboard = false
    @Published var includesInput = BundledInput.available
    var onInstallInput: (() -> Void)?
    var onSourceCheck: (() -> Void)?
    var onEngineCommand: ((EngineCommand) -> Void)?
    var onUpdate: (() -> Void)?
    var onCaretAccess: (() -> Void)?
    var onDirectSelection: (() -> Void)?
    func openCaretAccess() {
        if !testing && prefs.smartCaret { onCaretAccess?() }
    }
    @Published private(set) var hasMc = false
    @Published var shortcutNotice: String?
    @Published var loginNotice: String?
    @Published var keyNotice: String?
    private var bindings: [GlobalShortcut] = []
    var onAppearance: (() -> Void)?
    var onInfo: (() -> Void)?
    var onIntegrationSettings: (() -> Void)?
    var onCenter: (() -> Void)?
    var onFlash: ((String) -> Void)?
    private var testing = false
    init(storage: UserDefaults = .standard, engine: InputEngine = InputEngine()) {
        self.storage = storage
        self.engine = engine
        autoCheckUpdates = storage.object(forKey: "autoCheckUpdates") as? Bool ?? true
        updateNotifications = storage.object(forKey: "updateNotifications") as? Bool ?? true
        prefs = Preferences(storage)
    }
    func start(test: Bool = false) {
        testing = test
        engine.onChange = { [weak self] in self?.updateInfo() }
        engine.enableConversion(prefs.mcIntegration)
        engine.start()
        updateInfo()
        if test { return }
        hotKey.onTrigger = { [weak self] in
            // Let Carbon finish dispatching the hot key before asking TIS to select.
            DispatchQueue.main.async { self?.next() }
        }
        if prefs.directKeys { installBindings() }
        if let shortcut = prefs.shortcut, !hotKey.set(shortcut) {
            shortcutNotice = "快捷鍵已被占用，請重新設定。"
        }
        inspectServices()
    }
    func stop() {
        releaseBindings()
        engine.stop()
        hotKey.set(nil)
    }
    func setCapsLock(_ enabled: Bool) {
        guard info.capsLock != enabled else { return }
        info.capsLock = enabled
        onInfo?()
    }
    func updateInfo() {
        if onboard != engine.hasIntegrated {
            onboard = engine.hasIntegrated
            if onboard {
                inputNotice = nil
                if !testing && storage.bool(forKey: BundledInput.awaitingActivation) {
                    storage.removeObject(forKey: BundledInput.awaitingActivation)
                    setIntegration(true)
                }
            }
        }
        let present = engine.sources.contains { $0.isMcBopomofo }
        if hasMc != present { hasMc = present }
        var state = BadgeInfo(engine.current, engine.simplified)
        state.capsLock = info.capsLock
        let newKeys = availableKeys()
        if newKeys != enabledKeys {
            enabledKeys = newKeys
            if !testing && prefs.directKeys {
                releaseBindings()
                keyNotice = nil
                installBindings()
            }
        }
        if info != state {
            info = state
            onInfo?()
        }
    }
    func inspectServices() {
        guard !testing else { return }
        let status = SMAppService.mainApp.status
        login = status == .enabled || status == .requiresApproval
        loginNotice = status == .requiresApproval ? "請在系統設定的「登入項目」中允許。" : nil
    }
    func setLogin(_ value: Bool) {
        guard !testing else { return }
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            inspectServices()
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            inspectServices()
            loginNotice = "無法更新登入項目，請確認 App 在「應用程式」中。"
        }
    }
    func configureShortcut(_ shortcut: Shortcut?) -> Bool {
        if shortcut == prefs.shortcut && shortcutNotice == nil { return true }
        if !testing && !hotKey.set(shortcut) {
            shortcutNotice = "這組快捷鍵無法使用，請換一組。"
            return false
        }
        shortcutNotice = nil
        prefs.shortcut = shortcut
        return true
    }
    func next() {
        guard engine.cyclingSources.count > 1 else {
            onFlash?("只有一個輸入來源")
            return
        }
        if !engine.next() { onFlash?("目前無法切換輸入法") }
    }
    func select(_ id: String) {
        if !engine.select(id) { onFlash?("無法切換，請再試一次") }
    }
    private var enabledKeys = Set<Int>()
    private func availableKeys() -> Set<Int> {
        var keys = Set<Int>()
        if engine.sources.contains(where: { $0.symbol == "英" }) { keys.insert(1) }
        if engine.sources.contains(where: { $0.symbol == "日" }) { keys.insert(2) }
        if engine.canDirectConversion { keys.formUnion([3, 4]) }
        return keys
    }

    var integrationStatus: String {
        if !hasMc { return "尚未啟用注音" }
        if !prefs.mcIntegration { return "繁簡未開啟" }
        if info.simplified == nil { return "尚未讀到注音設定" }
        let native = engine.isMcBopomofo ? engine.current?.isIntegrated == true : onboard
        return (native ? "小古注音輸出" : "小麥注音輸出") + "  ·  " + info.modeName
    }

    var shortcutSummary: String {
        let labels = ["英文", "日文", "繁", "簡"]
        let list = enabledKeys.sorted().map { String($0) + " " + labels[$0 - 1] }
        return list.isEmpty ? "尚無可用的 Fn 快捷鍵" : "Fn " + list.joined(separator: "　")
    }

    func keyAvailable(_ key: Int) -> Bool { enabledKeys.contains(key) }

    func setIntegration(_ enabled: Bool) {
        prefs.mcIntegration = enabled
        engine.enableConversion(enabled)
        updateInfo()
    }

    private func releaseBindings() {
        for binding in bindings { binding.set(nil) }
        bindings.removeAll()
    }

    func setDirect(_ enabled: Bool) {
        prefs.directKeys = enabled
        keyNotice = nil
        if enabled { installBindings() } else { releaseBindings() }
    }

    private func installBindings() {
        guard !testing, bindings.isEmpty else { return }
        var failed: [String] = []
        for (index, shortcut) in Shortcut.direct.enumerated() {
            guard enabledKeys.contains(index + 1) else { continue }
            let hot = GlobalShortcut()
            hot.onTrigger = { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.prefs.directKeys else { return }
                    self.performDirect(index + 1)
                }
            }
            if hot.set(shortcut) { bindings.append(hot) } else { failed.append(shortcut.display) }
        }
        if !failed.isEmpty {
            keyNotice = failed.joined(separator: "、") + " 註冊失敗，請確認快捷鍵是否衝突。"
            onFlash?("部分 Fn 快捷鍵未啟用，請查看設定")
        }
    }

    // The caret follows Fn 1–3, independent of the system list order.
    // Both Chinese output modes share the same input source.
    func advanceCaret() {
        let current = info.letter == "A" ? 1 : info.letter == "あ" ? 2 : 3
        let cycle = (1...3).filter { enabledKeys.contains($0) }
        if let next = cycle.first(where: { $0 > current }) ?? cycle.first {
            performDirect(next)
        }
    }

    func performDirect(_ number: Int) {
        performInputAction { engine.direct(number) }
    }

    func toggleConversion() {
        guard engine.canDirectConversion else {
            onIntegrationSettings?()
            return
        }
        performInputAction { engine.toggleConversion() }
    }

    private func performInputAction(_ action: () -> InputEngine.DirectResult) {
        guard testing || !IsSecureEventInputEnabled() else {
            onFlash?("安全輸入中，暫停切換")
            return
        }
        switch action() {
        case .ok: onDirectSelection?()
        case .unavailable: onFlash?("找不到對應的輸入法")
        case .refused:
            onSourceCheck?()
            onFlash?("目前無法切換輸入法")
        case .modeUnavailable: onFlash?("無法設定注音的繁簡")
        }
    }
}
