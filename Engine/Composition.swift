import Carbon
import Foundation

/// Optional, per-controller advice. The native Zhuyin grid owns all typing.
final class AdviceSession {
    var task: Task<Void, Never>?
    private(set) var generation: UInt64 = 0
    private var history = ""
    private var lastCommit = Date.distantPast
    var correction: PendingCorrection?
    var priorRanking: String?

    static var enabled: Bool { UserDefaults.standard.object(forKey: "OnDeviceAdvice") as? Bool ?? true }
    static var highlight: Bool { UserDefaults.standard.object(forKey: "HighlightTypos") as? Bool ?? true }
    var context: String { Date().timeIntervalSince(lastCommit) < 30 ? history : "" }

    func remember(_ value: String) {
        guard Self.enabled, !IsSecureEventInputEnabled(), LocalAdvisor.isHan(value) else {
            history = ""
            return
        }
        history = String((context + value).suffix(64))
        lastCommit = Date()
    }

    func invalidate(clearContext: Bool = false) {
        generation &+= 1
        task?.cancel()
        task = nil
        correction = nil
        priorRanking = nil
        if clearContext { history = "" }
    }

    deinit { task?.cancel() }
}

/// The same typo can occur in a different editor, range or composition.
struct PendingCorrection {
    let suggestion: LocalAdvisor.Suggestion
    let anchor: CompositionAnchor

    func applying(to text: String, at current: CompositionAnchor?) -> String? {
        guard current == anchor else { return nil }
        return suggestion.applying(to: text)
    }
}

/// A result is valid only for the composition and marked range it observed.
/// The anchor stores no editor text and does not retain the editor.
struct CompositionAnchor: Equatable {
    let revision: UInt64
    let owner: ObjectIdentifier
    let range: NSRange

    init?(revision: UInt64, owner: AnyObject, range: NSRange, text: String) {
        guard range.location != NSNotFound, range.length == text.utf16.count, range.length > 0 else { return nil }
        self.revision = revision
        self.owner = ObjectIdentifier(owner)
        self.range = range
    }
}
