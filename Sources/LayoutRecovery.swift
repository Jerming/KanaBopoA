import AppKit
import ApplicationServices
import Carbon
import OSLog

// Optional, local test instrumentation. The only values it can emit are
// fixed pipeline stages, never text, keys, editor identities or positions.
private enum RecoveryStage: String {
    case started, attached, unavailable, baseline, editing, candidate, matched, applied, rejected
    case transient, boundary, readFailed, noMatch, readOnly
    private static let log: Logger? = CommandLine.arguments.contains("--diagnose-recovery")
        ? Logger(subsystem: "local.jerming.TypeSwitchMini", category: "Recovery") : nil
    private static let deadline = ProcessInfo.processInfo.systemUptime + 600
    func trace() {
        guard Self.log != nil, ProcessInfo.processInfo.systemUptime < Self.deadline else { return }
        Self.log?.debug("stage=\(self.rawValue, privacy: .public)")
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

    static var capsLock: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }
}

/// Lengths only until a pause, never a document snapshot or a key stream.
/// Require a run of actual insertions at the end of the same text control.
struct InsertionRun {
    // An optional 8-letter prefix and space, 26 layout keys and punctuation.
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
    func settled(at now: Double) -> Bool { eligible && (0.16...1.45).contains(now - time) }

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
        return Self(pid: pid, element: field,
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
        guard let other = refreshed() else { return false }
        return count == other.count && expected == other.selection
    }

    func select(_ range: NSRange) -> Bool {
        var span = CFRange(location: range.location, length: range.length)
        guard let param = AXValueCreate(.cfRange, &span), !IsSecureEventInputEnabled() else { return false }
        return AXUIElementSetAttributeValue(element,kAXSelectedTextRangeAttribute as CFString,param) == .success
    }

    var isWritable: Bool {
        for attr in [kAXSelectedTextAttribute, kAXSelectedTextRangeAttribute] {
            var writable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(element, attr as CFString, &writable) == .success,
                  writable.boolValue else { return false }
        }
        return true
    }

    func write(_ value: String) -> Bool {
        !IsSecureEventInputEnabled() &&
            AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, value as CFString) == .success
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
        // Some editors keep inserted text selected. Collapse only that exact range.
        let changed = NSRange(location: span.location, length: new.utf16.count)
        guard let after = refreshed(),
              after.count == NSMaxRange(changed), after.text(changed) == new else { return false }
        if after.selection == changed { _ = after.select(NSRange(location: after.count, length: 0)) }
        return true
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
    var label: String {
        switch self {
        case .zhuyin: return "已轉回注音"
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
    func change(reset: Bool) {
        Self.queue.async { [weak self] in self?.sample(reset: reset) }
    }
    private func sample(reset: Bool, retry: Bool = true) {
        guard live else { return }
        if reset || IsSecureEventInputEnabled() { previous = nil; revision += 1 }
        let focused = EditField.current(pid)
        if let focused, focused.selection.length > 0 { previous = nil; revision += 1; return }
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
                RecoveryStage.unavailable.trace()
                revision += 1; previous = nil
            }
            return
        }
        if previous == nil || !CFEqual(previous!, field.element) {
            revision += 1
            previous = field.element
            run.reset(field.count)
            RecoveryStage.baseline.trace()
            _ = Self.detector
            return
        }
        guard field.count != run.end else { return }
        revision += 1
        run.observe(field.count, now: ProcessInfo.processInfo.systemUptime)
        guard run.eligible else { return }
        RecoveryStage.editing.trace()
        let stamp = revision
        schedule(field, stamp: stamp, retry: false)
    }
    private func schedule(_ field: EditField, stamp: Int, retry: Bool) {
        Self.queue.asyncAfter(deadline: .now() + .milliseconds(retry ? 105 : 185)) { [weak self] in
            guard let self, self.live, self.revision == stamp, !IsSecureEventInputEnabled(),
                  self.run.settled(at: ProcessInfo.processInfo.systemUptime) else { return }
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            guard idle >= 0.13, field.matches(field.selection) else {
                RecoveryStage.transient.trace()
                if !retry { self.schedule(field, stamp: stamp, retry: true) }
                return
            }
            guard field.isWritable else { RecoveryStage.readOnly.trace(); return }
            self.check(field)
        }
    }
    private func check(_ field: EditField) {
        guard live, let added = field.text(run.range) else { RecoveryStage.readFailed.trace(); return }
        let before = run.start == 0 || added.first?.isWhitespace == true
            || InsertionRun.boundary(field.text(NSRange(location:run.start-1,length:1)) ?? "")
        guard let raw = InsertionRun.token(added, afterBoundary: before),
              live, !IsSecureEventInputEnabled() else { RecoveryStage.boundary.trace(); return }
        RecoveryStage.candidate.trace()
        let domain = InputChoice.integratedDomain as CFString
        let standard = (CFPreferencesCopyAppValue("KeyboardLayout" as CFString, domain) as? Int ?? 0) == 0
        let simplified = CFPreferencesCopyAppValue("ChineseConversionEnabled" as CFString, domain) as? Bool ?? false
        guard let match = RecoveredText.detect(raw, using: Self.detector, standard: standard,
                                               simplified: simplified) else { RecoveryStage.noMatch.trace(); return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.live else { return }
            RecoveryStage.matched.trace()
            self.ready(raw, match, field.element, field.count)
        }
    }

    static func apply(pid: pid_t, target: AXUIElement, length: Int, raw: String, word: String,
                      session: RecoverySession?, result: @escaping @MainActor (Bool) -> Void) {
        queue.async {
            func valid() -> Bool {
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.keyDown)
                guard let session else { return true }
                return session.live && idle >= 0.13 && session.run.end == length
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
        RecoveryStage.started.trace()
        var handle: AXObserver?
        guard AXObserverCreate(session.pid, { _, _, name, context in
            guard let context else { return }
            let owner = Unmanaged<LayoutEvents>.fromOpaque(context).takeUnretainedValue()
            owner.session.change(reset: name as String == kAXFocusedUIElementChangedNotification
                                    || name as String == kAXFocusedWindowChangedNotification)
        }, &handle) == .success, let handle else { RecoveryStage.unavailable.trace(); return }
        self.observer = handle
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(handle), .commonModes)
        DispatchQueue.global(qos:.utility).async { [self] in
            let app = AXUIElementCreateApplication(session.pid)
            guard AXUIElementSetMessagingTimeout(app,0.06) == .success else { return }
            var attached = false
            for name in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
                         kAXSelectedTextChangedNotification, kAXValueChangedNotification] {
                let status = AXObserverAddNotification(handle, app, name as CFString,
                                                       Unmanaged.passUnretained(self).toOpaque())
                if status == .success && (name == kAXSelectedTextChangedNotification ||
                                         name == kAXValueChangedNotification) { attached = true }
            }
            (attached ? RecoveryStage.attached : .unavailable).trace()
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
                if self.caps != RecoverySource.capsLock { self.refresh() }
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
        let trusted = AXIsProcessTrusted()
        caps = RecoverySource.capsLock
        if trusted { startPulse() } else { stopPulse() }
        let notice = trusted ? nil : "要使用此功能，請在「隱私權與安全性 → 輔助使用」允許小古注音。"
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
              RecoverySource.accepts(model.engine.current, capsLock: RecoverySource.capsLock),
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
            (ok ? RecoveryStage.applied : .rejected).trace()
            guard ok, self.events?.session === session, self.model.prefs.fixLayout,
                  self.model.engine.isCurrent(source), !IsSecureEventInputEnabled(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            let switched = source == target.id || self.model.engine.select(target.id)
            let expected = switched ? target.id : source
            let label = switched ? match.label : "已轉換文字，切換失敗"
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
