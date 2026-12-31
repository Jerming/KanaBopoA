import AppKit
import ApplicationServices
import Carbon
import IOKit.hidsystem

enum CapsLock {
    static var isOn: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }

    // Set an absolute state, never synthesize a toggle. The user may already
    // have released the lock while the editor was committing the replacement.
    static func turnOff() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS
        else { return false }
        defer { IOServiceClose(connection) }
        let key = Int32(kIOHIDCapsLockState)
        var locked = false
        guard IOHIDGetModifierLockState(connection, key, &locked) == KERN_SUCCESS else { return false }
        guard locked else { return true }
        guard IOHIDSetModifierLockState(connection, key, false) == KERN_SUCCESS else { return false }
        return IOHIDGetModifierLockState(connection, key, &locked) == KERN_SUCCESS && !locked
    }
}

// macOS can allow accessibility for selected apps without allowing
// keyboard event delivery. Never request broader access automatically.
enum RecoveryAccess: String {
    case unavailable, directOnly, directAndUnicode

    init(trusted: Bool, postEvents: Bool) {
        self = !trusted ? .unavailable : (postEvents ? .directAndUnicode : .directOnly)
    }

    static var current: Self {
        let trusted = AXIsProcessTrusted()
        return Self(trusted: trusted, postEvents: trusted && CGPreflightPostEventAccess())
    }

    var notice: String? {
        switch self {
        case .unavailable: return "請在 macOS 隱私權設定中允許小古注音使用輔助使用功能。"
        case .directOnly: return "macOS 只允許直接替換文字。部分網頁編輯器無法自動轉換。"
        case .directAndUnicode: return nil
        }
    }

    static func allowsEditing(selection: Bool, text: Bool, explicitlyEditable: Bool, postEvents: Bool) -> Bool {
        selection && (text || (explicitlyEditable && postEvents))
    }
}

enum RecoverySource {
    static func accepts(_ current: InputChoice?, capsLock: Bool) -> Bool {
        guard let current else { return false }
        switch current.id {
        case "com.apple.keylayout.US", "com.apple.keylayout.ABC": return true
        case "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese": return capsLock
        default: return capsLock && current.isIntegrated && !current.isPlain
        }
    }
}

/// Lengths only until a pause, never a document snapshot or a key stream.
/// Require a run of actual insertions at the end of the same text control.
struct InsertionRun {
    // Entire run, including any English prefix, first-tone spaces and punctuation.
    static let maxLength = 36
    private(set) var start = 0
    private(set) var end = 0
    private var additions = 0
    private var time = -Double.infinity

    mutating func reset(_ position: Int) {
        self = InsertionRun()
        start = position
        end = position
    }

    mutating func observe(_ position: Int, now: Double) {
        guard position != end else { return }
        // An editor can batch several fast insertions into a notification.
        // Never treat one bulk insertion as a complete run.
        if !(1...4).contains(position - end) {
            reset(position)
            return
        }
        if now - time > 2 { reset(end) }
        end = position
        additions += 1
        time = now
    }

    // Limit delayed work by actual edits, not by the global keyboard clock.
    // Remote keyboards and accessibility clients can update the editor
    // without resetting the local session's key-down timestamp.
    static let quiet: TimeInterval = 0.11
    func settled(at now: Double) -> Bool { eligible && (Self.quiet...1.45).contains(now - time) }

    var eligible: Bool { additions >= 3 && (5...Self.maxLength).contains(end - start) }
    var range: NSRange { NSRange(location: start, length: end - start) }

    static func token(_ inserted: String, afterBoundary: Bool) -> String? {
        // Allow a preceding Chinese sentence, but not a suffix cut out of
        // an address, identifier, command or long Latin string.
        guard afterBoundary else { return nil }
        let token = inserted.drop { $0 == " " || $0 == "\n" || $0 == "\t" }
        guard token.utf8.count >= 5, token.utf8.count <= Self.maxLength else { return nil }
        return String(token)
    }

    static func boundary(_ character: String) -> Bool {
        guard character.utf16.count == 1, let c = character.unicodeScalars.first else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(c) || (0x3400...0x9fff).contains(c.value)
            || "。！？；，、：「」".unicodeScalars.contains(c)
    }
}

struct EditField: TailEditor {
    let pid: pid_t
    let element: AXUIElement
    let textArea: Bool
    let explicitlyEditable: Bool
    let supportsDirectWrite: Bool
    let selection: NSRange
    let count: Int

    static func ordinary(_ role: String?, _ subrole: String?, _ protected: Bool) -> Bool {
        !protected && [kAXTextFieldRole, kAXTextAreaRole].contains(role ?? "")
            && (subrole == nil || subrole == "" || subrole == "AXStandardTextField")
    }

    static func current(_ pid: pid_t) -> Self? {
        guard !IsSecureEventInputEnabled(), AXIsProcessTrusted(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var item: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(app, 0.075) == .success else { return nil }
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &item)
        if status == .noValue || status == .attributeUnsupported {
            var window: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
                  let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
            let focused = window as! AXUIElement
            guard AXUIElementSetMessagingTimeout(focused, 0.075) == .success,
                  AXUIElementCopyAttributeValue(focused, kAXFocusedUIElementAttribute as CFString, &item) == .success
            else { return nil }
        } else if status != .success { return nil }
        guard let item, CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        let field = item as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              AXUIElementSetMessagingTimeout(field, 0.075) == .success else { return nil }
        func attributes(_ keys: [String]) -> [Any]? {
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(field, keys as CFArray, [], &result) == .success,
                  let values = result as? [Any], values.count == keys.count else { return nil }
            return values
        }
        // Establish that this is an ordinary editor before asking for even its length.
        guard let kind = attributes([kAXRoleAttribute, kAXSubroleAttribute, "AXProtectedContent",
                                    kAXEnabledAttribute, "AXEditable"]),
              ordinary(kind[0] as? String, kind[1] as? String, kind[2] as? Bool == true),
              kind[3] as? Bool != false, kind[4] as? Bool != false,
              !IsSecureEventInputEnabled(),
              let values = attributes([kAXSelectedTextRangeAttribute, kAXNumberOfCharactersAttribute]),
              let n = values[1] as? Int, n >= 0, n < Int32.max,
              CFGetTypeID(values[0] as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var selected = CFRange()
        guard AXValueGetValue(values[0] as! AXValue, .cfRange, &selected),
              selected.location >= 0, selected.length >= 0, selected.location <= n,
              selected.length <= n - selected.location else { return nil }
        // Freeze the first transport for this snapshot. A changed settable
        // attribute after selection must never send a second Unicode event.
        var canSet: DarwinBoolean = false
        let direct = AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &canSet)
        return Self(pid: pid, element: field, textArea: kind[0] as? String == kAXTextAreaRole,
                    explicitlyEditable: kind[4] as? Bool == true,
                    supportsDirectWrite: direct == .success && canSet.boolValue,
                    selection: NSRange(location: selected.location, length: selected.length), count: n)
    }

    func text(_ range: NSRange) -> String? {
        guard (1...InsertionRun.maxLength).contains(range.length), range.location >= 0, NSMaxRange(range) <= count,
              !IsSecureEventInputEnabled() else { return nil }
        var span = CFRange(location: range.location, length: range.length)
        var result: CFTypeRef?
        guard let param = AXValueCreate(.cfRange, &span) else { return nil }
        for key in [kAXStringForRangeParameterizedAttribute, kAXAttributedStringForRangeParameterizedAttribute] {
            guard !IsSecureEventInputEnabled() else { return nil }
            if AXUIElementCopyParameterizedAttributeValue(element, key as CFString, param, &result) == .success,
               let text = (result as? String) ?? (result as? NSAttributedString)?.string,
               text.utf16.count == range.length { return text }
        }
        return nil
    }

    func matches(_ expected: NSRange) -> Bool {
        // Web accessibility trees can lag a successful range selection.
        for delay in [0.0, 0.005, 0.011, 0.016] {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            guard let other = refreshed(), count == other.count else { return false }
            if other.selection == expected { return true }
            guard expected.length > 0, other.selection == selection else { return false }
        }
        return false
    }

    func select(_ range: NSRange) -> Bool {
        var span = CFRange(location: range.location, length: range.length)
        guard let param = AXValueCreate(.cfRange, &span), !IsSecureEventInputEnabled() else { return false }
        return AXUIElementSetAttributeValue(element,kAXSelectedTextRangeAttribute as CFString,param) == .success
    }

    private func writable(_ attribute: String) -> Bool {
        var flag: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &flag) == .success && flag.boolValue
    }

    var isWritable: Bool {
        return RecoveryAccess.allowsEditing(selection: writable(kAXSelectedTextRangeAttribute), text: supportsDirectWrite,
            explicitlyEditable: explicitlyEditable, postEvents: !supportsDirectWrite && explicitlyEditable && CGPreflightPostEventAccess())
    }

    func write(_ value: String) -> Bool {
        if !supportsDirectWrite {
            return explicitlyEditable && insertUnicode(value)
        }
        return !IsSecureEventInputEnabled() &&
            AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, value as CFString) == .success
    }

    // Some rich editors acknowledge AXSelectedText without applying it.
    // One printable Unicode payload to the verified process only. No paste,
    // shortcut, deletion, Return, global event stream or per-key sequence.
    func insertUnicode(_ value: String) -> Bool {
        let units = Array(value.utf16)
        guard (1...InsertionRun.maxLength).contains(units.count),
              value.unicodeScalars.allSatisfy({ (32...126).contains($0.value) ||
                  (0x3000...0x30ff).contains($0.value) || (0x3400...0x9fff).contains($0.value) ||
                  [0xff01, 0xff1f].contains($0.value) }),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        guard !IsSecureEventInputEnabled(), AXIsProcessTrusted(), CGPreflightPostEventAccess(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              CGEventSource.flagsState(.combinedSessionState).intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift]).isEmpty else { return false }
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    func refreshed() -> Self? {
        guard let after = Self.current(pid), CFEqual(element, after.element) else { return nil }
        return after
    }
}

/// A snapshot of one focused editor. Conversion and undo share the same
/// compare-before-write transaction, including a second check after selection.
protocol TailEditor {
    var count: Int { get }
    var selection: NSRange { get }
    var isWritable: Bool { get }
    func text(_ range: NSRange) -> String?
    func matches(_ expected: NSRange) -> Bool
    func select(_ range: NSRange) -> Bool
    func write(_ value: String) -> Bool
    var supportsDirectWrite: Bool { get }
    func insertUnicode(_ value: String) -> Bool
    func refreshed() -> Self?
}

extension TailEditor {
    var atEnd: Bool { selection.length == 0 && selection.location == count }

    func replace(_ old: String, with new: String, while valid: () -> Bool) -> Bool {
        let length = old.utf16.count
        guard atEnd, length > 0, length <= count else { return false }
        let span = NSRange(location: count - length, length: length)
        guard isWritable, matches(selection), text(span) == old, valid(), select(span) else { return false }
        guard matches(span), text(span) == old, valid(), write(new)
        else {
            if matches(span) { _ = select(selection) }
            return false
        }
        let changed = NSRange(location: span.location, length: new.utf16.count)
        // Read back, never assume that a successful API call changed text.
        // Return nil when focus, selection or contents have diverged.
        func confirmed() -> Bool? {
            for delay in [0.0, 0.006, 0.012, 0.018] {
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                guard let after = refreshed() else { return nil }
                if after.count == NSMaxRange(changed), after.text(changed) == new {
                    if after.selection == changed { _ = after.select(NSRange(location: after.count, length: 0)) }
                    return true
                }
                guard after.count == count, after.selection == span, after.text(span) == old else { return nil }
            }
            return false
        }
        guard let applied = confirmed() else { return false }
        if applied { return true }
        // Try the alternate transport only on a proven no-op. No second
        // attempt after a timeout, partial commit, changed focus or new edit.
        guard matches(span), text(span) == old else { return false }
        if supportsDirectWrite, valid(), insertUnicode(new), confirmed() == true { return true }
        if matches(span), text(span) == old { _ = select(selection) }
        return false
    }
}

/// Only replace text if the matching system input source is already enabled.
/// Japanese uses macOS Romaji typing, independent of the Chinese converter.
enum RecoveredText: Equatable, Sendable {
    case zhuyin(String)
    case japanese(String)

    var word: String {
        switch self {
        case .zhuyin(let value), .japanese(let value): return value
        }
    }
    // Called after the editor confirms the replacement. Only an in-place
    // repair in 小古 means Caps Lock interrupted the user's Chinese input.
    func finish(from source: String, to target: InputChoice, capsLock: Bool, turnOff: () -> Bool) -> String {
        switch self {
        case .zhuyin:
            guard source == target.id, target.isIntegrated, !target.isPlain, capsLock else { return "已轉回注音" }
            return turnOff() ? "已轉回注音，Caps Lock 已關閉" : "已轉回注音，請確認 Caps Lock"
        case .japanese: return "已轉回日文"
        }
    }

    func target(in engine: InputEngine) -> InputChoice? {
        switch self {
        case .zhuyin:
            guard let target = engine.conversionTarget, target.isIntegrated, !target.isPlain else { return nil }
            return target
        case .japanese:
            return engine.sources.first { $0.id == "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese" }
        }
    }
    static func detect(_ raw: String, using detector: LayoutDetector?, standard: Bool, simplified: Bool) -> Self? {
        if let kana = RomajiDetector.detect(raw) { return .japanese(kana) }
        guard standard, let detector, let match = detector.detect(raw) else { return nil }
        let word = simplified ? match.word.applyingTransform(
            StringTransform("Traditional-Simplified"), reverse: false) : match.word
        guard let word, !word.isEmpty else { return nil }
        return .zhuyin(word)
    }
}

// One worker owns all AX round trips and model loading. Never block the
// shortcut or IMK paths on a busy editor.
private final class RecoverySession: @unchecked Sendable {
    let pid: pid_t
    let source: String
    private let lock = NSLock()
    private var stopped = false
    private var live: Bool { lock.withLock { !stopped } }
    func stop() { lock.withLock { stopped = true } }

    private var previous: AXUIElement?
    private var emptyLine = false
    private var run = InsertionRun()
    private var revision = 0
    private var retryScheduled = false
    private static let queue = DispatchQueue(label:"guBopomofo.recovery", qos:.userInitiated)
    private static let detector = try? LayoutDetector.bundled()
    typealias Ready = @MainActor (String, RecoveredText, AXUIElement, Int) -> Void
    let ready: Ready
    init(pid: pid_t, source: String, ready: @escaping Ready) {
        self.pid = pid; self.source = source; self.ready = ready
    }
    // Some web runtimes don't publish the editor until an assistive client
    // requests the accessibility tree. This is scoped to the foreground
    // application and uses the existing macOS grant. No system preference.
    func prepareEditor(_ app: AXUIElement) {
        guard live, !IsSecureEventInputEnabled(), AXIsProcessTrusted(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &role) == .success,
              role as? String == kAXApplicationRole, EditField.current(pid) == nil,
              live, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
        else { return }
        Self.queue.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.sample(reset: false) }
    }
    func change(reset: Bool, edited: Bool = false) {
        Self.queue.async { [weak self] in self?.sample(reset: reset, edited: edited) }
    }
    private func sample(reset: Bool, edited: Bool = false, retry: Bool = true) {
        guard live else { return }
        if reset || IsSecureEventInputEnabled() { previous = nil; revision += 1 }
        let focused = EditField.current(pid)
        if let focused, focused.selection.length > 0 { previous = nil; revision += 1; return }
        // A blank contenteditable often exposes a placeholder line break
        // (caret 0, count 1). Preserve zero until the first 1/1 edit. Never
        // use the placeholder itself as text or operate on a non-tail range.
        if let field = focused, field.textArea, field.count == 1, field.selection.location == 0 {
            revision += 1
            previous = field.element
            emptyLine = true
            run.reset(0)
            return
        }
        guard let field = focused, field.atEnd else {
            // Some editors announce an edit before moving the caret. Allow
            // one settling pass, but never bridge a selection or a new focus.
            if retry, !IsSecureEventInputEnabled() {
                guard !retryScheduled else { return }
                retryScheduled = true
                Self.queue.asyncAfter(deadline: .now() + .milliseconds(28)) { [weak self] in
                    self?.retryScheduled = false
                    self?.sample(reset: false, retry: false)
                }
            } else {
                revision += 1; previous = nil
            }
            return
        }
        // A caret movement across one pre-existing character also goes
        // from 0/1 to 1/1. It is not evidence of an insertion.
        if emptyLine, field.count == 1, !edited, let previous, CFEqual(previous, field.element) { return }
        defer { emptyLine = false }
        if previous == nil || !CFEqual(previous!, field.element) || (emptyLine && field.count != 1) {
            revision += 1
            previous = field.element
            run.reset(field.count)
            _ = Self.detector
            return
        }
        guard field.count != run.end else { return }
        revision += 1
        run.observe(field.count, now: ProcessInfo.processInfo.systemUptime)
        guard run.eligible else { return }
        let stamp = revision
        schedule(field, stamp: stamp, retry: false)
    }
    private func schedule(_ field: EditField, stamp: Int, retry: Bool) {
        Self.queue.asyncAfter(deadline: .now() + (retry ? 0.045 : InsertionRun.quiet)) { [weak self] in
            guard let self, self.live, self.revision == stamp, !IsSecureEventInputEnabled(),
                  self.run.settled(at: ProcessInfo.processInfo.systemUptime) else { return }
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            guard idle >= InsertionRun.quiet, field.matches(field.selection) else {
                if !retry { self.schedule(field, stamp: stamp, retry: true) }
                return
            }
            guard field.isWritable else { return }
            self.check(field)
        }
    }
    private func check(_ field: EditField) {
        guard live, let added = field.text(run.range) else { return }
        let before = run.start == 0 || added.first?.isWhitespace == true
            || InsertionRun.boundary(field.text(NSRange(location:run.start-1,length:1)) ?? "")
        guard let raw = InsertionRun.token(added, afterBoundary: before),
              live, !IsSecureEventInputEnabled() else { return }
        let domain = InputChoice.integratedDomain as CFString
        let standard = (CFPreferencesCopyAppValue("KeyboardLayout" as CFString, domain) as? Int ?? 0) == 0
        let simplified = CFPreferencesCopyAppValue("ChineseConversionEnabled" as CFString, domain) as? Bool ?? false
        guard let match = RecoveredText.detect(raw, using: Self.detector, standard: standard,
                                               simplified: simplified) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.live else { return }
            self.ready(raw, match, field.element, field.count)
        }
    }

    static func apply(pid: pid_t, target: AXUIElement, length: Int, raw: String, word: String,
                      session: RecoverySession?, result: @escaping @MainActor (Bool) -> Void) {
        queue.async {
            func valid() -> Bool {
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.keyDown)
                guard let session else { return true }
                return session.live && idle >= InsertionRun.quiet && session.run.end == length
                    && session.run.settled(at: ProcessInfo.processInfo.systemUptime)
            }
            let field = EditField.current(pid)
            let ok = valid() && field.map {
                $0.count == length && CFEqual($0.element,target) && $0.replace(raw, with: word, while: valid)
            } == true
            DispatchQueue.main.async { result(ok) }
        }
    }
}

private final class LayoutEvents {
    private var observer: AXObserver?
    let session: RecoverySession
    init(_ session: RecoverySession) {
        self.session = session
        session.change(reset: true)
        var handle: AXObserver?
        guard AXObserverCreate(session.pid, { _, _, name, context in
            guard let context else { return }
            let owner = Unmanaged<LayoutEvents>.fromOpaque(context).takeUnretainedValue()
            owner.session.change(reset: name as String == kAXFocusedUIElementChangedNotification
                                    || name as String == kAXFocusedWindowChangedNotification,
                                 edited: name as String == kAXValueChangedNotification)
        }, &handle) == .success, let handle else { return }
        self.observer = handle
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(handle), .commonModes)
        DispatchQueue.global(qos:.utility).async { [self] in
            let app = AXUIElementCreateApplication(session.pid)
            guard AXUIElementSetMessagingTimeout(app,0.06) == .success else { return }
            session.prepareEditor(app)
            for name in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
                         kAXSelectedTextChangedNotification, kAXValueChangedNotification] {
                AXObserverAddNotification(handle, app, name as CFString,
                                          Unmanaged.passUnretained(self).toOpaque())
            }
            session.change(reset: false)
        }
    }
    func stop() {
        session.stop()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }
}

@MainActor
final class LayoutRecovery: NSObject {
    private let model: AppModel
    private var pulse: Timer?
    private var caps = false
    private var events: LayoutEvents?
    private var expiry: Timer?
    private var undoPanel: NSPanel?
    private var undoEdit: (() -> Void)?
    private var undoPID: pid_t?
    private var undoSource: String?
    private var busy = false
    private var requestedAccess = false
    private var observer: NSObjectProtocol?

    init(_ model: AppModel) {
        self.model = model
        super.init()
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object:nil, queue:.main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        stopPulse()
        events?.stop()
        events = nil
        dismiss()
    }

    private func english() -> String? {
        let current = model.engine.current
        return RecoverySource.accepts(current, capsLock: caps) ? current?.id : nil
    }

    private func stopPulse() {
        pulse?.invalidate()
        pulse = nil
    }

    // AX notifications can be missing or coalesced. Sample only geometry
    // while the keyboard is active. No keyboard hook, key codes or key text.
    private func startPulse() {
        guard pulse == nil else { return }
        let timer = Timer(timeInterval: 0.075, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                if self.caps != CapsLock.isOn { self.refresh() }
                guard !self.busy, let session = self.events?.session, !IsSecureEventInputEnabled(),
                      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 0.17
                else { return }
                session.change(reset: false)
            }
        }
        timer.tolerance = 0.012
        pulse = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func refresh() {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let active = model.prefs.fixLayout && model.onboard && !model.inputBusy
        if !active || pid != undoPID { dismiss() }
        guard active else {
            events?.stop(); events = nil
            stopPulse()
            if model.layoutNotice != nil { model.layoutNotice = nil }
            return
        }
        let access = RecoveryAccess.current
        let trusted = access != .unavailable
        caps = CapsLock.isOn
        if trusted { startPulse() } else { stopPulse() }
        let notice = access.notice
        if model.layoutNotice != notice { model.layoutNotice = notice }
        if !trusted && NSApp.isActive && !requestedAccess {
            requestedAccess = true
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }
        guard trusted, let pid, pid != getpid(), let source = english(),
              model.engine.conversionTarget?.isPlain == false else {
            events?.stop(); events = nil
            if !busy && model.engine.current?.id != undoSource { dismiss() }
            return
        }
        guard events?.session.pid != pid || events?.session.source != source else { return }
        events?.stop()
        if model.engine.current?.id != undoSource { dismiss() }
        let session = RecoverySession(pid:pid,source:source) { [weak self] raw, match, field, length in
            self?.apply(pid:pid, source:source, raw:raw, match:match, field:field, length:length)
        }
        events = LayoutEvents(session)
    }

    private func apply(pid: pid_t, source: String, raw: String, match: RecoveredText, field: AXUIElement, length: Int) {
        guard !busy, let session = events?.session, session.pid == pid, session.source == source,
              let target = match.target(in: model.engine),
              RecoverySource.accepts(model.engine.current, capsLock: CapsLock.isOn),
              model.prefs.fixLayout, !model.inputBusy, model.engine.isCurrent(source) else { return }
        // Leave an English greeting and its formatting intact. The selected
        // suffix alone is compared, replaced and held for undo.
        var raw = raw
        var word = match.word
        if let space = raw.firstIndex(of: " ") {
            let prefix = raw[...space]
            if word.hasPrefix(prefix) {
                raw.removeFirst(prefix.count)
                word.removeFirst(prefix.count)
            }
        }
        guard !raw.isEmpty, !word.isEmpty else { return }
        busy = true
        RecoverySession.apply(pid:pid, target:field, length:length, raw:raw, word:word, session:session) { [weak self] ok in
            guard let self else { return }
            self.busy = false
            guard ok, self.events?.session === session, self.model.prefs.fixLayout,
                  self.model.engine.isCurrent(source), !IsSecureEventInputEnabled(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            let switched = source == target.id || self.model.engine.select(target.id)
            let expected = switched ? target.id : source
            let label = switched
                ? match.finish(from: source, to: target, capsLock: CapsLock.isOn, turnOff: CapsLock.turnOff)
                : "已轉換文字，切換失敗"
            self.showUndo(pid: pid, source: expected, label: label) { [weak self] in
                guard let self, !self.busy else { return }
                guard self.model.engine.isCurrent(expected), self.model.prefs.fixLayout else { return }
                self.busy = true
                RecoverySession.apply(pid:pid, target:field, length:length-raw.utf16.count+word.utf16.count,
                                      raw:word, word:raw, session:nil) { [weak self] reverted in
                    guard let self else { return }
                    self.busy = false
                    if reverted && switched && source != target.id && self.model.engine.isCurrent(target.id)
                        && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                        _ = self.model.engine.select(source)
                    } else if !reverted { self.model.onFlash?("內容已變動，無法復原") }
                }
            }
        }
    }

    private func showUndo(pid: pid_t, source: String, label: String, action: @escaping () -> Void) {
        dismiss()
        guard let frame = NSScreen.main?.visibleFrame else { return }
        let view = NSStackView(views: [
            NSTextField(labelWithString: label),
            NSButton(title:"復原", target:self, action:#selector(undoChange))
        ])
        view.spacing = 14
        view.edgeInsets = NSEdgeInsets(top:9,left:15,bottom:9,right:12)
        let size = view.fittingSize
        let panel = NSPanel(contentRect:NSRect(origin:.zero,size:size),
                            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.contentView = view
        panel.setFrameOrigin(NSPoint(x:frame.maxX-size.width-22,y:frame.maxY-size.height-76))
        panel.orderFrontRegardless()
        undoPanel = panel; undoEdit = action; undoPID = pid; undoSource = source
        expiry = Timer.scheduledTimer(withTimeInterval:6,repeats:false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }
    @objc private func undoChange() {
        let action = undoEdit
        dismiss()
        action?()
    }
    private func dismiss() {
        expiry?.invalidate()
        expiry = nil; undoEdit = nil; undoPID = nil; undoSource = nil
        undoPanel?.orderOut(nil); undoPanel = nil
    }
}
