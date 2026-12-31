import Foundation

/// The input method only reads these preferences. The switcher owns all changes.
enum SwitcherAction: String, CaseIterable {
    case hud, caret, lock, reset, update

    static let domain = "local.jerming.TypeSwitchMini"
    static let name = Notification.Name("com.jerming.KanaBopoA.switcher.action")

    var title: String {
        switch self {
        case .hud: return "右上角浮窗"
        case .caret: return "文字游標提示"
        case .lock: return "鎖定浮窗位置"
        case .reset: return "移回右上角"
        case .update:
            return Self.updateTitle(
                installed: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                available: CFPreferencesCopyAppValue("availableUpdateVersion" as CFString, Self.domain as CFString),
                checked: CFPreferencesCopyAppValue("checkedCurrentVersion" as CFString, Self.domain as CFString))
        }
    }

    static func updateTitle(installed: String?, available: Any?, checked: Any?) -> String {
        // Match the switcher's MiniVersion grammar. Three Int.max components
        // separated by dots take at most 59 bytes on arm64.
        func parts(_ text: String) -> (Int, Int, Int)? {
            guard text.utf8.prefix(60).count < 60 else { return nil }
            let fields = text.split(separator: ".", omittingEmptySubsequences: false)
            guard (2...3).contains(fields.count), fields.allSatisfy({
                !$0.isEmpty && ($0.count == 1 || $0.first != "0") && $0.utf8.allSatisfy { (48...57).contains($0) }
            }) else { return nil }
            let values = fields.compactMap { Int($0) }
            guard values.count == fields.count else { return nil }
            return (values[0], values[1], values.count == 3 ? values[2] : 0)
        }
        guard let installed, let current = parts(installed) else { return "檢查更新…" }
        if let version = available as? String, let next = parts(version), next > current {
            // IMK can strip NSMenuItem.image when it forwards the menu.
            return "⬇️ 更新至 \(version)…"
        }
        return (checked as? String) == installed ? "當下最新" : "檢查更新…"
    }

    func checked(read: (String) -> Bool? = SwitcherAction.readFlag) -> Bool? {
        switch self {
        case .hud: return read("showHUD") ?? true
        case .caret: return read("smartCaret") ?? true
        case .lock: return read("locked") ?? false
        case .reset, .update: return nil
        }
    }

    private static func readFlag(_ key: String) -> Bool? {
        guard let value = CFPreferencesCopyAppValue(key as CFString, domain as CFString),
            CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value as? Bool
    }
}

/// This channel is visible to other processes. Accept only a fixed command,
/// never a path, a selector, a preference value or a user-provided argument.
enum MenuAction: String, Sendable {
    case userPhrases
    case excludedPhrases
    case reloadPhrases
    case syncSettings
    case about
    case systemReport
    case preferencesChanged

    static let name = Notification.Name("com.jerming.KanaBopoA.engine.action")
    static let settingsDidSync = Notification.Name("KanaBopoAEngineSettingsDidSync")
    static let preferencesDidChange = Notification.Name("KanaBopoAEnginePreferencesDidChange")

    init?(notification: Notification) {
        guard notification.name == Self.name, notification.userInfo?.isEmpty != false,
            let command = notification.object as? String else { return nil }
        self.init(rawValue: command)
    }

    init?(arguments: [String]) {
        guard arguments.count == 3, arguments[1] == "--action" else { return nil }
        self.init(rawValue: arguments[2])
    }

    // Resolve filenames inside the engine, then verify the item before handing
    // it to Launch Services. Never follow an alias or link to an application.
    static func isPhraseFile(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension == "txt",
            let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey, .isAliasFileKey, .isSymbolicLinkKey, .linkCountKey
            ]) else { return false }
        return values.isRegularFile == true && values.isAliasFile == false
            && values.isSymbolicLink == false && values.linkCount == 1
    }
}
