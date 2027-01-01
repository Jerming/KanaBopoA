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
    static let size = CGSize(width: 36, height: 35)
    static let body = CaretPanel.artwork
    static func image(_ glyph: String, capsLock: Bool = false) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            let colors: (Int, Int)
            switch glyph {
            case "繁", "ㄅ": colors = KeyArt.tone("ㄅ")
            case "简": colors = (0xAAE1FF, 0x6CB9FF)
            default: colors = KeyArt.tone(glyph)
            }
            KeyArt.rounded(body.insetBy(dx: 0.5, dy: 0.5), 9, NSColor(rgb: 0x323B57), NSColor(rgb: 0x141C30))
            KeyArt.rounded(body.insetBy(dx: 2, dy: 2), 7.5, NSColor(rgb: colors.0), NSColor(rgb: colors.1))
            KeyArt.drawText(
                glyph, center: CGPoint(x: body.midX, y: body.midY),
                font: KeyArt.font(for: glyph, size: glyph.count > 1 ? 12 : 17), color: NSColor(rgb: 0x132038))
            CapsLockSwitch.draw(in: CapsLockSwitch.caretRect, isOn: capsLock)
            return true
        }
        image.accessibilityDescription = capsLock ? glyph + "，Caps Lock 已開啟" : glyph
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

    func origin(top: CGFloat, screens: [CGRect], visible: [CGRect]? = nil) -> CGPoint? {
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
            guard frame.contains(point) else { return nil }
        }
        // Leave small composers and the system's input indicator unobstructed.
        // In large documents avoid covering the window controls above line one.
        let above = caret.maxY + 5
        let below = caret.minY - CaretArt.body.height - 5
        let fieldTop = field.flatMap { $0.isEmpty ? nil : top - $0.minY } ?? screen.maxY
        let compact = field.map { $0.height <= 72 } ?? false
        let fitsAbove = above + size.height <= min(compact ? screen.maxY : fieldTop, screen.maxY - 4)
        let useAbove = fitsAbove || below < screen.minY + 4
        let gap: CGFloat = useAbove ? 8 : 24
        let body = CaretArt.body
        let onRight = point.x + body.width + gap + 4 <= screen.maxX
        let x = (onRight ? point.x + gap : point.x - body.width - gap) - body.minX
        let y = useAbove ? above : below
        return Placement.clamp(CGPoint(x: x, y: y), size: size, to: screen)
    }
}

/// Geometry from a single, already validated editor, in AX screen coordinates.
/// The ordering is shared by native controls and web editors.
struct CaretGeometry {
    let field: CGRect?
    let offset: Int?
    let count: Int?

    private func usable(_ box: CGRect, maxWidth: CGFloat) -> Bool {
        guard box.origin.x.isFinite, box.origin.y.isFinite, (0...maxWidth).contains(box.size.width),
            (1...240).contains(box.size.height) else { return false }
        guard let field, !field.isEmpty else { return true }
        return field.insetBy(dx: -4, dy: -4).contains(CGPoint(x: box.minX, y: box.midY))
            && box.maxX <= field.maxX + 4
    }

    /// Native text views can return the empty range one line above the
    /// first glyph. Use geometry from a neighbor, never its text.
    func native(_ insertion: CGRect?, _ neighbor: CGRect?) -> CGRect? {
        guard var caret = insertion else { return nil }
        if let neighbor, usable(neighbor, maxWidth: 120) {
            let edge = offset == count ? neighbor.maxX : neighbor.minX
            if abs(caret.minX - edge) < 2 && abs(caret.maxY - neighbor.minY) < 2 {
                caret = CGRect(x: edge, y: neighbor.minY, width: 0, height: neighbor.height)
            }
        }
        if let field, !field.isEmpty, caret.midY < field.minY, caret.maxY >= field.minY - 2,
            caret.maxY + caret.height * 0.5 <= field.maxY {
            caret.origin.y += caret.height
        }
        return usable(caret, maxWidth: 8) ? caret : nil
    }

    func resolve(
        insertion: CGRect? = nil, neighbor: CGRect? = nil, marker: CGRect? = nil,
        run: CGRect? = nil, localOffset: Int? = nil, localCount: Int? = nil, singleLine: Bool = false
    ) -> CGRect? {
        func at(_ x: CGFloat, in box: CGRect) -> CGRect {
            CGRect(x: x, y: box.minY, width: 0, height: box.height)
        }
        if let caret = native(insertion, neighbor) { return caret }
        if let marker, usable(marker, maxWidth: 8) { return marker }
        if let neighbor, usable(neighbor, maxWidth: 120), let offset, let count, count > 0,
            (0...count).contains(offset) {
            return at(offset == count ? neighbor.maxX : neighbor.minX, in: neighbor)
        }
        // Some editors expose only a text run and two opaque markers. Their
        // relative offsets give an estimate between the measured end points.
        if let run, run.height <= 45, usable(run, maxWidth: 16000),
            let length = localCount ?? count, length > 0, length < NSNotFound,
            let index = localOffset ?? offset, (0...length).contains(index) {
            return at(run.minX + run.width * CGFloat(index) / CGFloat(length), in: run)
        }
        if let marker, offset == 0, usable(marker, maxWidth: 16000), marker.height <= 60 {
            return at(marker.minX, in: marker)
        }
        // An editor can offer only its frame. Use the edge of a compact field
        // without assuming a character index or guessing a line in a document.
        guard let field, field.width >= 24, usable(field, maxWidth: 16000),
            (10...72).contains(field.height) else { return nil }
        let edge = (offset ?? 0) > 0 ? field.maxX - 1 : field.minX
        if singleLine { return at(edge, in: field) }
        return CGRect(x: edge, y: field.minY, width: 0, height: min(field.height, 22))
    }
}

struct InputHintWindow {
    let id: UInt32
    let rect: CGRect
    let level: Int

    var surface: Bool {
        (level == 0 || level == Int(CGWindowLevelForKey(.floatingWindow)))
            && rect.width >= 160 && rect.height >= 72
    }
}

/// When an editor supplies no text geometry, retain only a point in its
/// foreground window. Use only geometry, never window titles, pixels, or keyboard events.
enum InputHint {
    static func windows(for pid: pid_t) -> [InputHintWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]] ?? []).compactMap { entry in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == pid,
                let number = entry[kCGWindowNumber as String] as? UInt32,
                let layer = entry[kCGWindowLayer as String] as? Int,
                let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat],
                let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return nil }
            return InputHintWindow(id: number, rect: rect, level: layer)
        }
    }

    // Only consider a newly visible, unambiguous floating indicator during
    // the short interval immediately following an actual input source change.
    static func locate(_ windows: [InputHintWindow], previous: Set<UInt32>) -> CGPoint? {
        let eligible = windows.filter { item in
            let box = item.rect
            let center = CGPoint(x: box.midX, y: box.midY)
            return !previous.contains(item.id)
                && item.level == Int(CGWindowLevelForKey(.floatingWindow))
                && (54...148).contains(box.width) && (50...126).contains(box.height)
                && (0.8...1.4).contains(box.width / box.height)
                && windows.contains { $0.surface && $0.rect.contains(center) }
        }
        guard eligible.count == 1, let box = eligible.first?.rect else { return nil }
        // The native indicator includes transparent margins and sits below the caret.
        return CGPoint(x: box.midX, y: box.minY + box.height * 0.16)
    }

    static func textPointer(_ cursor: NSCursor?) -> Bool {
        guard let cursor else { return false }
        return [NSCursor.iBeam, .iBeamCursorForVerticalLayout].contains { beam in
            if cursor == beam { return true }
            guard cursor.hotSpot == beam.hotSpot, cursor.image.size == beam.image.size,
                let image = cursor.image.tiffRepresentation else { return false }
            return image == beam.image.tiffRepresentation
        }
    }
}

struct InputHintState {
    private(set) var point: CGPoint?
    private var owner: InputHintWindow?
    private var pid: pid_t?
    private var previous: Set<UInt32> = []
    private var until: ContinuousClock.Instant?

    mutating func focus(_ current: pid_t) {
        if pid != current { self = InputHintState(); pid = current }
    }

    mutating func clicked(_ position: CGPoint?) {
        point = position
        owner = nil
        until = nil
    }

    mutating func switched() {
        until = ContinuousClock.now + .milliseconds(460)
    }

    var watching: Bool { until.map { ContinuousClock.now < $0 } ?? false }

    mutating func resolve(_ windows: [InputHintWindow]) -> CaretAnchor? {
        if watching, let indicator = InputHint.locate(windows, previous: previous) {
            point = indicator
            owner = nil
            until = nil
        }
        previous = Set(windows.map(\.id))
        guard let point else { return nil }
        if let owner {
            guard windows.contains(where: { $0.id == owner.id && $0.surface && $0.rect == owner.rect })
            else { clicked(nil); return nil }
        } else {
            guard let surface = windows.first(where: { $0.surface && $0.rect.contains(point) })
            else { clicked(nil); return nil }
            owner = surface
        }
        return CaretAnchor(rect: CGRect(x: point.x, y: point.y - 9, width: 0, height: 18), field: nil)
    }
}

enum CaretReading {
    case located(CaretAnchor)
    case unavailable
    case protected
    case excluded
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

    private static func unpack<T>(_ raw: Any?, _ type: AXValueType, into value: inout T) -> Bool {
        guard let raw, CFGetTypeID(raw as CFTypeRef) == AXValueGetTypeID() else { return false }
        let ax = raw as! AXValue
        guard AXValueGetType(ax) == type else { return false }
        return withUnsafeMutablePointer(to: &value) { AXValueGetValue(ax, type, $0) }
    }

    /// Runs only on a serial worker. Do not fetch AXValue, AXSelectedText, or any text content.
    static func read(_ pid: pid_t, geometryOnly: Bool = false) -> CaretReading {
        guard AXIsProcessTrusted() else { return .excluded }
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, 0.065) == .success else { return .unavailable }
        var object: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &object)
        if status == .noValue || status == .attributeUnsupported {
            // Some UI toolkits expose focus on the key window only. Check
            // that window, without walking child controls or reading text.
            var win: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success,
                let win, CFGetTypeID(win) == AXUIElementGetTypeID()
            else { return .unavailable }
            let window = win as! AXUIElement
            guard AXUIElementSetMessagingTimeout(window, 0.065) == .success,
                AXUIElementCopyAttributeValue(window, kAXFocusedUIElementAttribute as CFString, &object)
                    == .success
            else { return .unavailable }
        } else if status != .success {
            return .unavailable
        }
        guard let object, CFGetTypeID(object) == AXUIElementGetTypeID() else { return .unavailable }
        return read(element: object as! AXUIElement, geometryOnly: geometryOnly)
    }

    private static func parameter(_ element: AXUIElement, _ key: String, _ value: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, key as CFString, value, &result) == .success
        else { return nil }
        return result
    }

    private static func rect(_ raw: CFTypeRef?) -> CGRect? {
        var box = CGRect.zero
        return unpack(raw, .cgRect, into: &box) && box.size.height > 0 ? box : nil
    }

    private static func bounds(_ element: AXUIElement, _ index: Int, _ length: Int) -> CGRect? {
        var span = CFRange(location: index, length: length)
        guard let param = AXValueCreate(.cfRange, &span) else { return nil }
        return rect(parameter(element, kAXBoundsForRangeParameterizedAttribute as String, param))
    }

    /// Use only the node owning the selected marker, not the document tree.
    /// Treat markers as opaque objects. Never decode their bytes or fetch strings.
    private static func markerPosition(_ field: AXUIElement, geometry: CaretGeometry,
                                       neighbor: CGRect?, singleLine: Bool) -> CGRect? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, "AXSelectedTextMarkerRange" as CFString, &raw) == .success,
            let raw, CFGetTypeID(raw) == AXTextMarkerRangeGetTypeID()
        else { return geometry.resolve(neighbor: neighbor, singleLine: singleLine) }
        let start = AXTextMarkerRangeCopyStartMarker(raw as! AXTextMarkerRange)
        let caret = AXTextMarkerRangeCreate(nil, start, start)
        let marker = rect(parameter(field, "AXBoundsForTextMarkerRange", caret))
        if let marker, let point = geometry.native(marker, nil) { return point }
        if let target = parameter(field, "AXUIElementForTextMarker", start),
            CFGetTypeID(target) == AXUIElementGetTypeID(), let frame = geometry.field, !frame.isEmpty {
            let node = target as! AXUIElement
            var data: CFArray?
            var origin = CGPoint.zero, size = CGSize.zero
            let keys = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute]
            if AXUIElementSetMessagingTimeout(node, 0.065) == .success,
                AXUIElementCopyMultipleAttributeValues(node, keys as CFArray, [], &data) == .success,
                let values = data as? [Any], values.count == 3,
                let role = values[0] as? String, role == kAXStaticTextRole || role == kAXGroupRole,
                unpack(values[1], .cgPoint, into: &origin), unpack(values[2], .cgSize, into: &size),
                let span = parameter(field, "AXTextMarkerRangeForUIElement", node),
                CFGetTypeID(span) == AXTextMarkerRangeGetTypeID() {
                let from = AXTextMarkerRangeCopyStartMarker(span as! AXTextMarkerRange)
                let leading = AXTextMarkerRangeCreate(nil, from, start)
                if let length = parameter(field, "AXLengthForTextMarkerRange", span) as? Int,
                    let index = parameter(field, "AXLengthForTextMarkerRange", leading) as? Int {
                    let run = CGRect(origin: origin, size: size)
                    if role == kAXStaticTextRole || (length <= 1 && index == 0) {
                        return geometry.resolve(neighbor: neighbor, marker: marker,
                            run: run, localOffset: index, localCount: length,
                            singleLine: singleLine)
                    }
                }
            }
        }
        return geometry.resolve(neighbor: neighbor, marker: marker, singleLine: singleLine)
    }

    // Secure controls can supply a caret rectangle via opaque markers. Never
    // request an offset, a length, neighboring glyphs, or text from these fields.
    private static func protectedPosition(_ element: AXUIElement, frame: CGRect?) -> CaretReading {
        var raw: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &raw) == .success,
           let raw, CFGetTypeID(raw) == AXTextMarkerRangeGetTypeID() {
            let start = AXTextMarkerRangeCopyStartMarker(raw as! AXTextMarkerRange)
            let marker = AXTextMarkerRangeCreate(nil, start, start)
            let bounds = rect(parameter(element, "AXBoundsForTextMarkerRange", marker))
            if let box = CaretGeometry(field: frame, offset: nil, count: nil).native(bounds, nil) {
                return .located(CaretAnchor(rect: box, field: frame))
            }
        }
        guard let frame, frame.width >= 10, (6...240).contains(frame.height) else { return .protected }
        let edge = CGRect(x: frame.minX, y: frame.minY, width: 0, height: min(48, frame.height))
        return .located(CaretAnchor(rect: edge, field: frame))
    }

    static func read(element: AXUIElement, geometryOnly: Bool = false) -> CaretReading {
        guard AXUIElementSetMessagingTimeout(element, 0.065) == .success else { return .unavailable }
        let keys = [kAXRoleAttribute, kAXSubroleAttribute, "AXEditable", kAXPositionAttribute, kAXSizeAttribute]
        var results: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &results) == .success,
            let values = results as? [Any], values.count == keys.count
        else { return .unavailable }
        let role = values[0] as? String ?? ""
        let subrole = values[1] as? String
        var origin = CGPoint.zero, size = CGSize.zero
        var frame: CGRect?
        if unpack(values[3], .cgPoint, into: &origin), unpack(values[4], .cgSize, into: &size),
            size.width > 0, size.height > 0 { frame = CGRect(origin: origin, size: size) }
        if subrole == kAXSecureTextFieldSubrole || role == "AXSecureTextField" {
            return protectedPosition(element, frame: frame)
        }
        guard allowed(role: role, subrole: subrole, editable: values[2] as? Bool == true)
        else { return .excluded }
        if geometryOnly || IsSecureEventInputEnabled() { return protectedPosition(element, frame: frame) }
        let metrics = [kAXSelectedTextRangeAttribute, kAXNumberOfCharactersAttribute]
        var data: CFArray?
        var offset: Int?
        var count: Int?
        if AXUIElementCopyMultipleAttributeValues(element, metrics as CFArray, [], &data) == .success,
           let values = data as? [Any], values.count == metrics.count {
            var range = CFRange()
            if unpack(values[0], .cfRange, into: &range), range.location >= 0,
               range.location != NSNotFound, range.length >= 0 { offset = range.location }
            count = (values[1] as? NSNumber)?.intValue
        }
        // Some editors expose only opaque text markers. Always try those
        // before estimating, even if the numeric range API failed entirely.
        let geometry = CaretGeometry(field: frame, offset: offset, count: count)
        var neighbor: CGRect?
        if let offset {
            let insertion = bounds(element, offset, 0)
            if let count, count > 0, offset <= count {
                neighbor = bounds(element, min(offset, count - 1), 1)
            }
            if let caret = geometry.native(insertion, neighbor) {
                return .located(CaretAnchor(rect: caret, field: frame))
            }
        }
        let single = [kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role)
        guard let caret = markerPosition(element, geometry: geometry, neighbor: neighbor, singleLine: single)
        else { return .unavailable }
        return .located(CaretAnchor(rect: caret, field: frame))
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

/// Keep one nonactivating panel attached to the active editor.
final class SmartCaret {
    struct Environment {
        var frontPID: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        var secure: () -> Bool = { IsSecureEventInputEnabled() }
        var trusted: () -> Bool = { AXIsProcessTrusted() }
        var locate: (pid_t) -> CaretReading = { CaretReader.read($0) }
        var secureLocate: (pid_t) -> CaretReading = { CaretReader.read($0, geometryOnly: true) }
        var windows: (pid_t) -> [InputHintWindow] = InputHint.windows
    }

    private let model: AppModel
    private let environment: Environment
    private let worker = DispatchQueue(label: "local.jerming.TypeSwitchMini.caret", qos: .userInitiated)
    private var listening = false
    private var enabled = false
    private var active = false
    static let nativeVisibility = Notification.Name("com.jerming.KanaBopoA.engine.caret")
    private var nativeLease: Timer?
    private var lastNative = false
    private var statusTimer: Timer?
    private var wasSecure = false
    private var lastGlyph: String?
    private var hints = InputHintState()
    private var pressed: (point: CGPoint, text: Bool)?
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
    private var waitingForRetry = false
    private var tracking: Timer?
    private var nextCheck = ContinuousClock.now
    private(set) var panel: CaretPanel?
    var onMenu: ((NSPoint) -> Void)?
    private(set) var displayedGlyph: String?
    private var displayedCapsLock = false
    private enum GlyphAction: String {
        case conversion = "切換繁簡", cycle = "切換輸入法", menu = "開啟輸入法選單"
    }
    private var displayedAction: GlyphAction?
    private var glyphAction: GlyphAction {
        if model.info.isBopomofo && model.info.simplified != nil { return .conversion }
        return model.prefs.clickSwitch ? .cycle : .menu
    }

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
            let distributed = DistributedNotificationCenter.default()
            let report = distributed.addObserver(
                forName: Self.nativeVisibility, object: nil, queue: .main
            ) { [weak self] note in self?.nativeReport(note) }
            observers.append((distributed, report))
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [
                NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            ] {
                let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] event in
                    guard let self else { return }
                    self.cancelLease()
                    self.hide()
                    self.detachEditor()
                    if event.name != NSWorkspace.willSleepNotification {
                        self.giveNativePriority()
                        self.refreshAccess()
                    }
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
        cancelLease()
        statusTimer?.invalidate()
        statusTimer = nil
        removeMonitor()
        stopAccessTimer()
        hide()
    }

    func syncPreferences() {
        guard active else { return }
        syncStatusTimer()
        if let glyph = displayedGlyph { updateImage(glyph) }
        guard enabled != model.prefs.smartCaret else { return }
        enabled = model.prefs.smartCaret
        lastGlyph = model.info.caretGlyph
        lastNative = model.info.usesNativeCaret
        if enabled {
            wasSecure = environment.secure()
            giveNativePriority()
            refreshAccess()
        } else {
            cancelLease()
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
        if environment.secure() {
            removeMonitor()
            trigger()
            return
        }
        guard trusted, !prefersNative else {
            removeMonitor()
            hide()
            return
        }
        stopAccessTimer()
        guard listening else { return }
        if monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseUp, .scrollWheel]
            ) { [weak self] event in self?.pointerEvent(event) }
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
        if hints.watching {
            trigger(retry: true)
        } else {
            editorChanged(selection: false)
        }
    }

    private func pointerEvent(_ event: NSEvent) {
        if environment.secure() { securityChanged(); return }
        guard let pid = target else { hide(); return }
        if event.type == .scrollWheel {
            if hints.point != nil || hints.watching { hide() }
            trigger(retry: true)
            return
        }
        guard let point = event.cgEvent?.location else { invalidateLookup(); trigger(retry: true); return }
        let isText = InputHint.textPointer(NSCursor.currentSystem)
        if event.type == .leftMouseDown {
            pressed = (point, isText)
            return
        }
        let click = pressed.map { hypot($0.point.x - point.x, $0.point.y - point.y) <= 4 } ?? true
        let text = isText || pressed?.text == true
        // Invalidate the old lookup, not its last good frame. A click can
        // move the insertion point without changing the focused editor.
        invalidateLookup()
        hints.focus(pid)
        if click && text { hints.clicked(point) }
        trigger(retry: true)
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

    private var prefersNative: Bool {
        nativeLease != nil && model.info.usesNativeCaret && !environment.secure()
    }

    private func cancelLease() {
        nativeLease?.invalidate()
        nativeLease = nil
    }

    // Share the secure-input status timer with the HUD, including HUD-only
    // mode. Read the lock directly without capturing key or pointer events.
    private func syncStatusTimer() {
        guard listening, model.prefs.showHUD || model.prefs.smartCaret else {
            statusTimer?.invalidate()
            statusTimer = nil
            return
        }
        updateCapsLock()
        guard statusTimer == nil else { return }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.updateCapsLock()
            if self.enabled { self.securityChanged() }
        }
        timer.tolerance = 0.015
        statusTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateCapsLock() {
        model.setCapsLock(CapsLockSwitch.isOn)
    }

    private func securityChanged() {
        let secure = environment.secure()
        guard enabled, secure != wasSecure else { return }
        wasSecure = secure
        cancelLease()
        removeMonitor()
        hide()
        if secure {
            trigger(delay: 0)
        } else {
            giveNativePriority()
            resumeFallback()
        }
    }

    // Only the IMK process draws while it has a valid position. Expire this
    // claim if notifications stop, including after an input service restart.
    private func deferToNative(for interval: TimeInterval) {
        if nativeLease == nil {
            removeMonitor()
            hide()
        }
        cancelLease()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] timer in
            guard let self, self.nativeLease === timer else { return }
            self.cancelLease()
            self.resumeFallback()
        }
        nativeLease = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func giveNativePriority() {
        if enabled, model.info.usesNativeCaret, !environment.secure(), nativeLease == nil {
            deferToNative(for: 0.18)
        }
    }

    func nativeReport(_ note: Notification) {
        guard enabled, model.info.usesNativeCaret, !environment.secure(),
              note.name == Self.nativeVisibility, note.userInfo?.isEmpty != false,
              let state = note.object as? String else { return }
        switch state {
        case "visible": deferToNative(for: 2.1)
        case "unavailable":
            cancelLease()
            resumeFallback()
        default: break
        }
    }

    func inputChanged() {
        // A Caps Lock change must not cause a new caret lookup, alter the
        // native handoff or move the current panel.
        if let glyph = displayedGlyph { updateImage(glyph) }
        guard model.info.caretGlyph != lastGlyph || model.info.usesNativeCaret != lastNative else { return }
        sourceSelected()
    }

    func sourceSelected() {
        let enteringNative = !lastNative && model.info.usesNativeCaret
        lastNative = model.info.usesNativeCaret
        lastGlyph = model.info.caretGlyph
        if !lastNative { cancelLease() }
        if enteringNative { giveNativePriority() }
        resumeFallback()
    }

    private func resumeFallback() {
        guard enabled, !prefersNative else { return }
        if listening && monitor == nil && !environment.secure() { refreshAccess() }
        if listening, !environment.secure(), let pid = target {
            hints.focus(pid)
            hints.switched()
        }
        trigger(retry: true)
    }

    func editorChanged(selection: Bool) {
        if !selection { hide() }
        trigger(delay: selection ? 20 : 70, retry: !selection)
    }

    private var target: pid_t? {
        guard enabled, !prefersNative, model.caretTrusted || environment.secure(), model.info.caretGlyph != nil,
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
        // A user action takes precedence over a slow retry for a missing field.
        if waitingForRetry && delay < 300 {
            pending?.cancel()
            pending = nil
        }
        guard pending == nil else { return }
        waitingForRetry = delay >= 300
        let ticket = generation
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.generation == ticket else { return }
            self.pending = nil
            self.waitingForRetry = false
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
        let secure = environment.secure()
        worker.async { [weak self] in
            let trust = environment.trusted()
            let reading: CaretReading
            if secure {
                reading = trust ? environment.secureLocate(pid) : .protected
            } else {
                reading = trust ? environment.locate(pid) : .excluded
            }
            let windows: [InputHintWindow]
            if !secure, case .unavailable = reading { windows = environment.windows(pid) }
            else { windows = [] }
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
                guard self.environment.secure() == secure else {
                    self.hide()
                    self.trigger(delay: 0)
                    return
                }
                guard trust || secure else { self.setAccess(false); return }
                guard self.target == pid, let glyph = self.model.info.caretGlyph else { self.hide(); return }
                let anchor: CaretAnchor?
                var useCorner = secure
                switch reading {
                case .located(let position):
                    self.hints = InputHintState()
                    anchor = position
                case .protected:
                    useCorner = true
                    self.hints = InputHintState()
                    anchor = nil
                case .unavailable where secure, .excluded:
                    self.hints = InputHintState()
                    anchor = nil
                case .unavailable:
                    self.hints.focus(pid)
                    anchor = self.hints.resolve(windows)
                    if self.hints.watching && !self.needsRefresh { self.trigger(delay: 95) }
                }
                let screens = NSScreen.screens
                guard let top = screens.first?.frame.maxY,
                    let pos = anchor?.origin(
                        top: top, screens: screens.map(\.frame), visible: screens.map(\.visibleFrame))
                else {
                    if useCorner, let area = (NSScreen.main ?? screens.first)?.visibleFrame {
                        let point = CGPoint(x: area.maxX - CaretArt.size.width - 24, y: area.maxY - 112)
                        self.display(glyph, at: Placement.clamp(point, size: CaretArt.size, to: area), pid: pid)
                        return
                    }
                    if case .unavailable = reading, retry || self.needsRefresh {
                        if !self.needsRefresh { self.trigger(delay: 300) }
                    } else {
                        self.dismissPanel()
                        if retry && !self.needsRefresh { self.trigger(delay: 300) }
                    }
                    return
                }
                self.display(glyph, at: pos, pid: pid)
            }
        }
    }

    private func updateImage(_ glyph: String) {
        let capsLock = model.info.capsLock
        let action = glyphAction
        guard displayedGlyph != glyph || displayedCapsLock != capsLock || displayedAction != action else { return }
        displayedGlyph = glyph
        displayedCapsLock = capsLock
        displayedAction = action
        panel?.setBadge(CaretArt.image(glyph, capsLock: capsLock), capsLock: capsLock,
                        actionLabel: action.rawValue)
    }

    private func display(_ glyph: String, at origin: CGPoint, pid: pid_t) {
        if panel == nil {
            let window = CaretPanel(size: CaretArt.size)
            window.onActivateGlyph = { [weak self] in self?.activateGlyph() }
            panel = window
        }
        updateImage(glyph)
        panel?.show(at: origin)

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

    private func activateGlyph() {
        guard let panel, panel.isVisible, target != nil,
              displayedGlyph == model.info.caretGlyph else { return }
        switch glyphAction {
        case .conversion: model.toggleConversion()
        case .cycle: model.next()
        case .menu: onMenu?(NSPoint(x: panel.frame.minX, y: panel.frame.minY))
        }
    }

    private func dismissPanel() {
        tracking?.invalidate()
        tracking = nil
        displayedGlyph = nil
        if panel?.isVisible == true { panel?.dismiss() }
    }

    private func invalidateLookup() {
        hints = InputHintState()
        pressed = nil
        generation &+= 1
        pending?.cancel()
        pending = nil
        waitingForRetry = false
        needsRefresh = false
        retryOnMiss = false
    }

    private func hide() {
        invalidateLookup()
        dismissPanel()
    }
}
