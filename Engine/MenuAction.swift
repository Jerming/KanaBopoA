import Foundation

/// This channel is visible to other processes. Accept only a fixed command,
/// never a path, a selector, a preference value or a user-provided argument.
enum MenuAction: String, Sendable {
    case userPhrases
    case excludedPhrases
    case reloadPhrases
    case syncSettings

    static let name = Notification.Name("com.jerming.KanaBopoA.engine.action")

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
