import AppKit
import ApplicationServices
import Carbon

extension BadgeInfo {
    // The small label describes only the active input source. A cached McBopomofo
    // preference must never masquerade as the active English or Japanese mode.
    var caretGlyph: String? {
        guard letter != "–" else { return nil }
        return isBopomofo && simplified != nil ? conversion : letter
    }
}

enum CaretArt {
    static let size = CGSize(width: 34, height: 30)
    static func image(_ glyph: String) -> NSImage {
        let image = NSImage(size: size, flipped: false) { bounds in
            let colors: (Int, Int)
            switch glyph {
            case "繁", "ㄅ": colors = KeyArt.tone("ㄅ")
            case "简": colors = (0xAAE1FF, 0x6CB9FF)
            default: colors = KeyArt.tone(glyph)
            }
            KeyArt.rounded(bounds.insetBy(dx: 0.5, dy: 0.5), 9, NSColor(rgb: 0x323B57), NSColor(rgb: 0x141C30))
            KeyArt.rounded(bounds.insetBy(dx: 2, dy: 2), 7.5, NSColor(rgb: colors.0), NSColor(rgb: colors.1))
            KeyArt.drawText(
                glyph, center: CGPoint(x: bounds.midX, y: bounds.midY),
                font: KeyArt.font(for: glyph, size: glyph.count > 1 ? 12 : 17), color: NSColor(rgb: 0x132038))
            return true
        }
        image.accessibilityDescription = glyph
        return image
    }
}

/// AX uses the top-left corner of the main display, including for secondary displays.
struct CaretAnchor {
    let rect: CGRect
    let field: CGRect?

    private func appKit(_ r: CGRect, _ top: CGFloat) -> CGRect {
        CGRect(x: r.origin.x, y: top - r.maxY, width: r.width, height: r.height)
    }

    func origin(top: CGFloat, screens: [CGRect], click: CGPoint?, visible: [CGRect]? = nil) -> CGPoint? {
        // An insertion point is usually zero pixels wide.
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width >= 0,
            rect.size.width <= 120, rect.size.height > 0, rect.size.height <= 240
        else { return nil }
        let caret = appKit(rect, top)
        let point = CGPoint(x: caret.minX, y: caret.midY)
        let size = CaretArt.size
        // Full-screen controls can occupy the space normally reserved for the
        // menu bar or Dock. Match the physical display first, then clamp the
        // badge to the usable portion without excluding edge controls.
        guard let index = screens.firstIndex(where: { $0.contains(point) }) else { return nil }
        var screen = screens[index]
        if let visible, visible.indices.contains(index) { screen = screen.intersection(visible[index]) }
        guard screen.width > size.width + 8, screen.height > size.height + 8 else { return nil }
        if let field, !field.isEmpty {
            let frame = appKit(field, top).insetBy(dx: -4, dy: -4)
            guard frame.contains(point), click.map({ frame.contains($0) }) ?? true else { return nil }
        } else if let click {
            // Some editors expose range bounds but no enclosing field bounds.
            guard caret.insetBy(dx: -36, dy: -8).contains(click) else { return nil }
        }
        // The first line in TextEdit is directly under the traffic lights.
        // Prefer the body of the editor. Leave room for macOS's blue input badge.
        let above = caret.maxY + 5
        let below = caret.minY - size.height - 5
        let fieldTop = field.flatMap { $0.isEmpty ? nil : top - $0.minY } ?? screen.maxY
        let fitsAbove = above + size.height <= min(fieldTop, screen.maxY - 4)
        let useAbove = fitsAbove || below < screen.minY + 4
        let gap: CGFloat = useAbove ? 8 : 24
        let x = point.x + size.width + gap + 4 <= screen.maxX ? point.x + gap : point.x - size.width - gap
        let y = useAbove ? above : below
        return Placement.clamp(CGPoint(x: x, y: y), size: size, to: screen)
    }
}

enum CaretReader {
    static func allowed(role: String, subrole: String?, editable: Bool) -> Bool {
        guard subrole != kAXSecureTextFieldSubrole, role != "AXSecureTextField" else { return false }
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField": return true
        case "AXWebArea", kAXGroupRole, "AXDocument": return editable
        default: return false
        }
    }

    // Some single-line fields expose only the control bounds. Anchor at
    // the leading edge for offset zero, the trailing edge for an unknown
    // nonzero position. Never infer character widths by reading the text.
    static func singleLineAnchor(_ field: CGRect, role: String, subrole: String?, offset: Int) -> CGRect? {
        guard allowed(role: role, subrole: subrole, editable: false),
            [kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role),
            field.minX.isFinite, field.minY.isFinite, field.width >= 24, field.width <= 16000,
            (10...72).contains(field.height), offset >= 0, offset != NSNotFound
        else { return nil }
        return CGRect(x: offset == 0 ? field.minX : field.maxX - 1, y: field.minY, width: 0, height: field.height)
    }

    private static func unpack<T>(_ raw: Any?, _ type: AXValueType, into value: inout T) -> Bool {
        guard let raw, CFGetTypeID(raw as CFTypeRef) == AXValueGetTypeID() else { return false }
        let ax = raw as! AXValue
        guard AXValueGetType(ax) == type else { return false }
        return withUnsafeMutablePointer(to: &value) { AXValueGetValue(ax, type, $0) }
    }

    /// Runs only on a serial worker. Do not fetch AXValue, AXSelectedText, or any text content.
    static func locate(_ pid: pid_t) -> CaretAnchor? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, 0.065) == .success else { return nil }
        var object: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &object)
        if status == .noValue || status == .attributeUnsupported {
            // Some UI toolkits expose focus on the key window only. Check
            // that window, without walking child controls or reading text.
            var win: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success,
                let win, CFGetTypeID(win) == AXUIElementGetTypeID()
            else { return nil }
            let window = win as! AXUIElement
            guard AXUIElementSetMessagingTimeout(window, 0.065) == .success,
                AXUIElementCopyAttributeValue(window, kAXFocusedUIElementAttribute as CFString, &object)
                    == .success
            else { return nil }
        } else if status != .success {
            return nil
        }
        guard let object, CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return anchor(of: object as! AXUIElement)
    }

    static func anchor(of element: AXUIElement) -> CaretAnchor? {
        guard AXUIElementSetMessagingTimeout(element, 0.065) == .success else { return nil }
        let keys = [
            kAXRoleAttribute, kAXSubroleAttribute, "AXEditable",
            kAXSelectedTextRangeAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXNumberOfCharactersAttribute,
        ]
        var results: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &results) == .success,
            let values = results as? [Any], values.count == keys.count,
            let role = values[0] as? String,
            allowed(role: role, subrole: values[1] as? String, editable: values[2] as? Bool == true)
        else { return nil }

        var range = CFRange()
        guard unpack(values[3], .cfRange, into: &range), range.location >= 0, range.location != NSNotFound,
            range.length >= 0
        else { return nil }
        func bounds(_ index: Int, _ length: Int) -> CGRect? {
            var span = CFRange(location: index, length: length)
            var raw: CFTypeRef?
            var r = CGRect.zero
            guard let param = AXValueCreate(.cfRange, &span),
                AXUIElementCopyParameterizedAttributeValue(
                    element, kAXBoundsForRangeParameterizedAttribute as CFString, param, &raw
                ) == .success, unpack(raw, .cgRect, into: &r), r.size.height > 0,
                r.origin.x.isFinite, r.origin.y.isFinite, r.height <= 240
            else { return nil }
            return r
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        var frame: CGRect?
        if unpack(values[4], .cgPoint, into: &point), unpack(values[5], .cgSize, into: &size) {
            frame = CGRect(origin: point, size: size)
        }
        // Some NSTextViews return a zero-length AX rectangle exactly one line
        // too high. Compare against a neighboring glyph's geometry only.
        var insertion = bounds(range.location, 0)
        if let count = (values[6] as? NSNumber)?.intValue, count > 0, range.location <= count {
            let atEnd = range.location == count
            if let neighbor = bounds(atEnd ? count - 1 : range.location, 1) {
                let edge = atEnd ? neighbor.maxX : neighbor.minX
                if let raw = insertion {
                    if abs(raw.minX - edge) < 2 && abs(raw.maxY - neighbor.minY) < 2 {
                        insertion = CGRect(x: raw.minX, y: neighbor.minY, width: 0, height: neighbor.height)
                    }
                } else if neighbor.width < 120 {
                    insertion = CGRect(x: edge, y: neighbor.minY, width: 0, height: neighbor.height)
                }
            }
        }
        if insertion == nil, let frame {
            insertion = singleLineAnchor(frame, role: role, subrole: values[1] as? String, offset: range.location)
        }
        guard var caret = insertion else { return nil }
        if let frame, !frame.isEmpty, caret.midY < frame.minY, caret.maxY >= frame.minY - 2,
            caret.maxY + caret.height * 0.5 <= frame.maxY
        {
            // Empty editor, no neighbor to measure.
            caret.origin.y += caret.height
        }
        return CaretAnchor(rect: caret, field: frame)
    }
}

/// Listen only to the active editor. AX notifications carry no keystrokes.
private final class EditorEvents {
    let pid: pid_t
    private let observer: AXObserver
    private let changed: (Bool) -> Void

    init?(_ pid: pid_t, changed: @escaping (Bool) -> Void) {
        var handle: AXObserver?
        let created = AXObserverCreate(
            pid,
            { _, _, name, context in
                guard let context else { return }
                let target = Unmanaged<EditorEvents>.fromOpaque(context).takeUnretainedValue()
                target.changed(name as String == kAXSelectedTextChangedNotification)
            }, &handle)
        guard created == .success, let handle else { return nil }
        self.pid = pid
        observer = handle
        self.changed = changed
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func attach() {
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, 0.065) == .success else { return }
        for name in [
            kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
            kAXSelectedTextChangedNotification,
        ] {
            _ = AXObserverAddNotification(
                observer, app, name as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
    }

    func invalidate() {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

/// Keep one click-through panel attached to the active editor.
final class SmartCaret {
    struct Environment {
        var frontPID: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        var secure: () -> Bool = { IsSecureEventInputEnabled() }
        var trusted: () -> Bool = { AXIsProcessTrusted() }
        var locate: (pid_t) -> CaretAnchor? = CaretReader.locate
    }

    private let model: AppModel
    private let environment: Environment
    private let worker = DispatchQueue(label: "local.jerming.TypeSwitchMini.caret", qos: .userInitiated)
    private var listening = false
    private var enabled = false
    private var active = false
    private var lastGlyph: String?
    private var monitor: Any?
    private var editor: EditorEvents?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var accessTimer: Timer?
    private var accessPending = false
    private var requested = false
    private var generation: UInt = 0
    private var pending: DispatchWorkItem?
    private var checking = false
    private var needsRefresh = false
    private var retryOnMiss = false
    private var tracking: Timer?
    private var nextCheck = ContinuousClock.now
    private(set) var panel: FloatingPanel?
    private(set) var displayedGlyph: String?
    private var icon = NSImageView(frame: CGRect(origin: .zero, size: CaretArt.size))

    init(_ model: AppModel, environment: Environment = Environment()) {
        self.model = model
        self.environment = environment
    }

    func start(listen: Bool = true) {
        guard !active else { return }
        active = true
        listening = listen
        lastGlyph = model.info.caretGlyph
        if listen {
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [
                NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            ] {
                let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] event in
                    guard let self else { return }
                    self.hide()
                    self.detachEditor()
                    if event.name != NSWorkspace.willSleepNotification { self.refreshAccess() }
                }
                observers.append((workspace, token))
            }
            let center = NotificationCenter.default
            let token = center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                queue: .main
            ) { [weak self] _ in self?.editorChanged(selection: false) }
            observers.append((center, token))
        }
        syncPreferences()
    }

    func stop() {
        active = false
        enabled = false
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        removeMonitor()
        stopAccessTimer()
        hide()
    }

    func syncPreferences() {
        guard active, enabled != model.prefs.smartCaret else { return }
        enabled = model.prefs.smartCaret
        lastGlyph = model.info.caretGlyph
        if enabled {
            refreshAccess()
        } else {
            removeMonitor()
            stopAccessTimer()
            hide()
        }
    }

    func refreshAccess() {
        guard enabled, !accessPending else { return }
        accessPending = true
        let trusted = environment.trusted
        worker.async { [weak self] in
            let allowed = trusted()
            DispatchQueue.main.async {
                guard let self else { return }
                self.accessPending = false
                guard self.enabled else { return }
                self.setAccess(allowed)
            }
        }
    }

    private func setAccess(_ trusted: Bool) {
        if model.caretTrusted != trusted { model.caretTrusted = trusted }
        guard trusted else {
            removeMonitor()
            hide()
            return
        }
        stopAccessTimer()
        guard listening else { return }
        if monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .scrollWheel]) { [weak self] _ in
                self?.trigger()
            }
        }
        guard let pid = environment.frontPID(), pid > 0, pid != getpid(), editor?.pid != pid else { return }
        detachEditor()
        if let source = EditorEvents(
            pid,
            changed: { [weak self] moved in
                guard let self, self.editor?.pid == pid, self.environment.frontPID() == pid else { return }
                self.editorChanged(selection: moved)
            })
        {
            editor = source
            worker.async { source.attach() }
        }
        editorChanged(selection: false)
    }

    private func detachEditor() {
        editor?.invalidate()
        editor = nil
    }

    private func removeMonitor() {
        detachEditor()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func stopAccessTimer() {
        accessTimer?.invalidate()
        accessTimer = nil
    }

    func requestAccess() {
        guard enabled, listening else { return }
        // User explicitly pressed the permission button. Never ask at launch.
        if !requested {
            requested = true
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        stopAccessTimer()
        let deadline = ContinuousClock.now + .seconds(120)
        accessTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, self.enabled, ContinuousClock.now < deadline else {
                timer.invalidate()
                return
            }
            self.refreshAccess()
        }
    }

    func inputChanged() {
        let glyph = model.info.caretGlyph
        guard glyph != lastGlyph else { return }
        lastGlyph = glyph
        trigger()
    }

    func editorChanged(selection: Bool) {
        if !selection { hide() }
        trigger(delay: selection ? 20 : 70, retry: !selection)
    }

    private var target: pid_t? {
        guard enabled, model.caretTrusted, !environment.secure(), model.info.caretGlyph != nil,
            let pid = environment.frontPID(), pid > 0, pid != getpid()
        else { return nil }
        return pid
    }

    // Coalesce bursts without postponing the lookup on every keystroke. Only one
    // AX call chain can be active, even if an application stops responding.
    func trigger(delay: Int = 32, retry: Bool = false) {
        guard let pid = target else { hide(); return }
        retryOnMiss = retryOnMiss || retry
        if checking { needsRefresh = true; return }
        guard pending == nil else { return }
        let ticket = generation
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.generation == ticket else { return }
            self.pending = nil
            guard self.target == pid else { self.hide(); return }
            self.lookup(ticket, pid)
        }
        pending = job
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: job)
    }

    private func lookup(_ ticket: UInt, _ pid: pid_t) {
        checking = true
        let retry = retryOnMiss
        retryOnMiss = false
        let environment = self.environment
        worker.async { [weak self] in
            let trust = environment.trusted()
            let anchor = trust ? environment.locate(pid) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.checking = false
                defer {
                    if self.needsRefresh {
                        self.needsRefresh = false
                        self.trigger(delay: 20)
                    }
                }
                guard self.generation == ticket else { return }
                guard trust else { self.setAccess(false); return }
                guard self.target == pid, let glyph = self.model.info.caretGlyph else { self.hide(); return }
                let screens = NSScreen.screens
                guard let top = screens.first?.frame.maxY,
                    let pos = anchor?.origin(
                        top: top, screens: screens.map(\.frame), click: nil, visible: screens.map(\.visibleFrame))
                else {
                    self.dismissPanel()
                    if retry && !self.needsRefresh { self.trigger(delay: 300) }
                    return
                }
                self.display(glyph, at: pos, pid: pid)
            }
        }
    }

    private func display(_ glyph: String, at origin: CGPoint, pid: pid_t) {
        let win = panel ?? FloatingPanel(CaretArt.size)
        if panel == nil {
            win.ignoresMouseEvents = true
            win.acceptsMouseMovedEvents = false
            win.contentView = icon
            panel = win
        }
        if displayedGlyph != glyph {
            displayedGlyph = glyph
            icon.image = CaretArt.image(glyph)
        }
        if win.frame.origin != origin { win.setFrameOrigin(origin) }
        if !win.isVisible { win.orderFrontRegardless() }

        // Some editors report neither window movement nor selection changes.
        // Recheck geometry once per idle second, only while a badge is visible.
        nextCheck = ContinuousClock.now + .milliseconds(900)
        guard tracking == nil else { return }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            guard self.target == pid else { self.hide(); return }
            if ContinuousClock.now >= self.nextCheck { self.trigger() }
        }
        tracking = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func dismissPanel() {
        tracking?.invalidate()
        tracking = nil
        displayedGlyph = nil
        if panel?.isVisible == true { panel?.orderOut(nil) }
    }

    private func hide() {
        generation &+= 1
        pending?.cancel()
        pending = nil
        needsRefresh = false
        retryOnMiss = false
        dismissPanel()
    }
}
