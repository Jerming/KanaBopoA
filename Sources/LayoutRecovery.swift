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
    var nativeSpan: NSRange? = nil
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
        return Self(pid: pid, element: field, textArea: kind[0] as? String == kAXTextAreaRole,
                    selection: NSRange(location: selected.location, length: selected.length), count: n)
    }

    // Contenteditable preserves a typed trailing space as NBSP. Inserting
    // more text can turn it back into a normal space. Keep every UTF-16
    // offset intact and normalize only a trailing space of the checked run.
    static func keyText(_ value: String, textArea: Bool) -> String {
        guard textArea, value.last == "\u{a0}" else { return value }
        return String(value.dropLast()) + " "
    }

    // A placeholder line break spans the empty line without drawing a
    // character. A real one-character field can also have its caret at 0.
    // Only trust the former when the editor reports all three rectangles.
    static func emptyLineGeometry(_ start: CGRect, _ glyph: CGRect, _ end: CGRect) -> Bool {
        glyph.width == 0 && glyph.height == 0 &&
            start.height > 0 && end.height > 0 &&
            abs(start.midY - end.midY) < min(start.height, end.height) / 2 &&
            abs(start.midX - end.midX) > max(start.height, end.height)
    }

    func hasPlaceholder() -> Bool {
        func box(_ location: Int, _ length: Int) -> CGRect? {
            var range = CFRange(location: location, length: length)
            var value: CFTypeRef?
            var rect = CGRect.zero
            guard !IsSecureEventInputEnabled(), let query = AXValueCreate(.cfRange, &range),
                  AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                              query, &value) == .success,
                  let value, CFGetTypeID(value) == AXValueGetTypeID(),
                  AXValueGetValue(value as! AXValue, .cgRect, &rect),
                  !rect.isNull, !rect.isInfinite else { return nil }
            return rect
        }
        guard textArea, count == 1, selection == NSRange(location: 0, length: 0),
              let glyph = box(0, 1), glyph.size == .zero,
              let start = box(0, 0), let end = box(1, 0) else { return false }
        return Self.emptyLineGeometry(start, glyph, end)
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
               text.utf16.count == range.length { return Self.keyText(text, textArea: textArea) }
        }
        return nil
    }

    func matches(_ expected: NSRange) -> Bool {
        // Web accessibility trees can lag a successful range selection.
        for delay in [0.0, 0.005, 0.011, 0.016] {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            guard let other = refreshed(), count == other.count else { return false }
            if other.selection == expected { return true }
            guard other.selection == selection else { return false }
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
        writable(kAXSelectedTextRangeAttribute) && writable(kAXSelectedTextAttribute)
    }

    func write(_ value: String) -> Bool {
        if let span = nativeSpan {
            guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  matches(value.isEmpty ? span : selection) else { return false }
            return NativeTransport.send(.init(editor: pid, stamp: ProcessInfo.processInfo.systemUptime,
                text: value, start: value.isEmpty ? span.location : -1, length: value.isEmpty ? span.length : 0))
        }
        return !IsSecureEventInputEnabled() &&
            AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, value as CFString) == .success
    }

    func refreshed() -> Self? {
        guard var after = Self.current(pid), CFEqual(element, after.element) else { return nil }
        after.nativeSpan = nativeSpan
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
    func refreshed() -> Self?
}

extension TailEditor {
    var atEnd: Bool { selection.length == 0 && selection.location == count }

    // An AX setter may delete its selection and then fail to insert. Only
    // write nonempty text at an empty caret. Never select the original until
    // the same editor has independently returned both complete ranges.
    func replace(_ old: String, with new: String, onUnchanged: () -> Void = {},
                 while valid: () -> Bool) -> Bool {
        let length = old.utf16.count
        let size = new.utf16.count
        guard atEnd, length > 0, length <= min(count, InsertionRun.maxLength),
              (1...InsertionRun.maxLength).contains(size), old != new,
              count <= Int(Int32.max) - size else { return false }
        let span = NSRange(location: count - length, length: length)
        let appended = NSRange(location: count, length: size)
        let stagedEnd = NSRange(location: NSMaxRange(appended), length: 0)
        let result = NSRange(location: span.location, length: size)
        let end = NSRange(location: NSMaxRange(result), length: 0)
        let delays = [0.0, 0.006, 0.012, 0.024]

        guard isWritable, matches(selection), text(span) == old, valid(),
              matches(selection), valid(), write(new) else { return false }

        func both(_ field: Self) -> Bool {
            field.count == stagedEnd.location && field.text(span) == old && field.text(appended) == new
        }
        func verifyAppend() -> Self? {
            for delay in delays {
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                guard let field = refreshed() else { return nil }
                if both(field) {
                    guard field.selection == stagedEnd || field.selection == appended else { return nil }
                    return field
                }
                guard field.count == count, field.selection == selection, field.text(span) == old else { return nil }
            }
            // No unfamiliar state, no changed text and no selection was ever
            // observed. A clean no-op permits one native IMK attempt.
            if valid() { onUnchanged() }
            return nil
        }
        guard let staged = verifyAppend(), valid(), staged.isWritable,
              staged.matches(staged.selection), both(staged), valid() else { return false }

        // If selection is delayed or deletion fails, release only our own
        // verified selection. Never undo a user's edit or replay text.
        var finished = false
        defer {
            if !finished, let pending = refreshed(), both(pending),
               pending.selection == span, pending.matches(span) {
                _ = pending.select(stagedEnd)
            }
        }
        guard staged.select(span), staged.matches(span), both(staged), valid(),
              staged.matches(span), valid(), staged.write("") else { return false }

        // Deleting the original normally leaves the caret before the new
        // text. Do not switch input sources until the caret is clear.
        for delay in delays {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            guard let field = refreshed() else { return false }
            if field.count == end.location, field.text(result) == new {
                if field.selection != end {
                    let start = NSRange(location: span.location, length: 0)
                    guard field.selection == start || field.selection == result,
                          field.matches(field.selection), field.select(end), field.matches(end) else { return false }
                }
                guard let final = refreshed(), final.count == end.location, final.selection == end,
                      final.text(result) == new, valid() else { return false }
                finished = true
                return true
            }
            guard both(field), field.selection == span else { return false }
        }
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
    private var placeholder = false
    private var pulsePending = false
    private var nextIdleSample = 0.0
    private var sampleFastUntil = 0.0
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
    // Some web views offer the focused field after activation, but emit
    // neither a focus nor an edit notification. Keep a length-only baseline
    // without queuing AX round trips behind a slow or blocked editor.
    func pulse(recentKey: Bool) {
        guard lock.withLock({
            if stopped || pulsePending { return false }
            pulsePending = true
            return true
        }) else { return }
        Self.queue.async { [weak self] in
            guard let self else { return }
            defer { self.lock.withLock { self.pulsePending = false } }
            let now = ProcessInfo.processInfo.systemUptime
            let fast = recentKey || now < self.sampleFastUntil
            guard fast || now >= self.nextIdleSample else { return }
            self.nextIdleSample = now + 0.14
            self.sample(reset: false, retry: fast)
        }
    }
    private func sample(reset: Bool, edited: Bool = false, retry: Bool = true) {
        guard live else { return }
        if reset || IsSecureEventInputEnabled() { previous = nil; revision += 1 }
        let focused = EditField.current(pid)
        if let focused, focused.selection.length > 0 { previous = nil; revision += 1; return }
        // A blank contenteditable often exposes a placeholder line break
        // (caret 0, count 1). Preserve zero until the first confirmed edit. Never
        // use the placeholder itself as text or operate on a non-tail range.
        if let field = focused, field.textArea, field.count == 1, field.selection.location == 0 {
            let sameField = previous.map { CFEqual($0, field.element) } ?? false
            if !emptyLine || !sameField {
                placeholder = field.hasPlaceholder()
            }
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
        if emptyLine, !placeholder, field.count == 1, !edited, let previous, CFEqual(previous, field.element) { return }
        defer { emptyLine = false; placeholder = false }
        if previous == nil || !CFEqual(previous!, field.element) || (emptyLine && !placeholder && field.count != 1) {
            revision += 1
            previous = field.element
            run.reset(field.count)
            _ = Self.detector
            return
        }
        guard field.count != run.end else { return }
        revision += 1
        let now = ProcessInfo.processInfo.systemUptime
        sampleFastUntil = now + 0.6
        run.observe(field.count, now: now)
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
                      session: RecoverySession?, native: Bool = false,
                      started: TimeInterval = ProcessInfo.processInfo.systemUptime,
                      result: @escaping @MainActor (Bool, Bool) -> Void) {
        queue.async {
            func valid() -> Bool {
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.keyDown)
                guard elapsed < 1, idle >= elapsed, !IsSecureEventInputEnabled(),
                      CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.leftMouseDown) >= elapsed,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
                guard let session else { return true }
                return session.live && idle >= InsertionRun.quiet && session.run.end == length
                    && session.run.settled(at: ProcessInfo.processInfo.systemUptime)
            }
            var unchanged = false
            let ok = valid() && EditField.current(pid).map { snapshot in
                var field = snapshot
                let count = raw.utf16.count
                guard field.count == length, length >= count, CFEqual(field.element,target) else { return false }
                if native { field.nativeSpan = NSRange(location: length - count, length: count) }
                return field.replace(raw, with: word, onUnchanged: { unchanged = true }, while: valid)
            } == true
            let ignored = !native && unchanged && valid()
            DispatchQueue.main.async { result(ok, ignored) }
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

    // AX notifications and local key-down timestamps can both be absent.
    // Sample geometry only. No keyboard hook, key codes or key text.
    private func startPulse() {
        guard pulse == nil else { return }
        let timer = Timer(timeInterval: 0.075, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                if self.caps != CapsLock.isOn { self.refresh() }
                guard !self.busy, let session = self.events?.session, !IsSecureEventInputEnabled()
                else { return }
                session.pulse(recentKey: CGEventSource.secondsSinceLastEventType(
                    .combinedSessionState, eventType: .keyDown) < 0.17)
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
        let trusted = AXIsProcessTrusted()
        caps = CapsLock.isOn
        if trusted { startPulse() } else { stopPulse() }
        let notice = trusted ? nil : "請在 macOS 隱私權設定中允許小古注音使用輔助使用功能。"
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
        let started = ProcessInfo.processInfo.systemUptime
        let old = raw, new = word
        func stillHere() -> Bool {
            model.prefs.fixLayout && model.onboard && !model.inputBusy && !IsSecureEventInputEnabled()
                && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        func finish(_ ok: Bool, native: Bool) {
            busy = false
            guard stillHere(), model.engine.isCurrent(native ? target.id : source) else { return }
            guard ok else {
                model.onFlash?("未完成轉換，請確認文字")
                if native && source != target.id && Self.idle(since: started) { _ = model.engine.select(source) }
                return
            }
            let switched = native || source == target.id || model.engine.select(target.id)
            let expected = switched ? target.id : source
            let label = switched
                ? match.finish(from: source, to: target, capsLock: CapsLock.isOn, turnOff: CapsLock.turnOff)
                : "已轉換文字，切換失敗"
            showUndo(pid: pid, source: expected, label: label) { [weak self] in
                guard let self, !self.busy else { return }
                guard self.model.engine.isCurrent(expected), self.model.prefs.fixLayout else { return }
                self.busy = true
                RecoverySession.apply(pid:pid, target:field, length:length-old.utf16.count+new.utf16.count,
                                      raw:new, word:old, session:nil, native:native) { [weak self] reverted, _ in
                    guard let self else { return }
                    self.busy = false
                    if reverted && switched && source != target.id && self.model.engine.isCurrent(target.id)
                        && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                        _ = self.model.engine.select(source)
                    } else if !reverted { self.model.onFlash?("內容已變動，無法復原") }
                }
            }
        }
        RecoverySession.apply(pid:pid, target:field, length:length, raw:old, word:new, session:session,
                              started:started) { ok, ignored in
            guard self.events?.session === session, stillHere(), self.model.engine.isCurrent(source)
            else { self.busy = false; return }
            // A web editor may advertise a working AX setter, then leave
            // the text untouched. IMK is available only while 小古 is active.
            guard !ok, ignored, case .zhuyin = match, target.isIntegrated, !target.isPlain,
                  Self.idle(since: started),
                  source == target.id || self.model.engine.select(target.id)
            else { finish(ok, native: false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (source == target.id ? 0.02 : 0.14)) {
                guard stillHere(), self.model.engine.isCurrent(target.id), Self.idle(since: started)
                else { finish(false, native: true); return }
                RecoverySession.apply(pid:pid, target:field, length:length, raw:old, word:new, session:nil,
                                      native:true, started:started) { result, _ in
                    finish(result, native: true)
                }
            }
        }
    }

    private static func idle(since start: TimeInterval) -> Bool {
        let age = ProcessInfo.processInfo.systemUptime - start
        return age < 1 && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType:.keyDown) >= age
            && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType:.leftMouseDown) >= age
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
