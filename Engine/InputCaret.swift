import AppKit
import Carbon
import InputMethodKit

/// Use the inline offset already passed to setMarkedText. The optional
/// document-access APIs can return NSNotFound even when the caret is available.
enum InputCaretGeometry {
    static let size = CGSize(width: 34, height: 30)
    // Keep the panel's transparent margins even when Caps Lock is off.
    static let artwork = CGRect(origin: CGPoint(x: 2, y: 0), size: size)
    static let panelSize = CGSize(width: artwork.maxX, height: artwork.maxY + 5)

    static func panelOrigin(_ origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x - artwork.minX, y: origin.y - artwork.minY)
    }

    static func position(
        cursorIndex: Int, screens: [(frame: CGRect, visible: CGRect)], read: (Int) -> CGRect?
    ) -> CGPoint? {
        if cursorIndex > 0, cursorIndex != NSNotFound,
           let rect = read(cursorIndex), let point = origin(rect, screens: screens) { return point }
        // Without marked text IMK defines zero as the current insertion point.
        guard let rect = read(0) else { return nil }
        return origin(rect, screens: screens)
    }

    static func origin(_ rect: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> CGPoint? {
        guard rect.origin != .zero, rect.origin.x.isFinite, rect.origin.y.isFinite,
              (0...120).contains(rect.size.width), (1...240).contains(rect.size.height) else { return nil }
        let point = CGPoint(x: rect.minX, y: rect.midY)
        guard let display = screens.first(where: { $0.frame.contains(point) }) else { return nil }
        let area = display.frame.intersection(display.visible).insetBy(dx: 4, dy: 4)
        // Reserve six points above the artwork for the five-point overhang.
        guard !area.isNull, area.width > size.width, area.height > size.height + 2 else { return nil }
        let top = area.maxY - 2
        let above = rect.maxY + 5
        let below = rect.minY - size.height - 5
        let useAbove = above + size.height <= top || below < area.minY
        let gap: CGFloat = useAbove ? 8 : 24
        let x = point.x + size.width + gap <= area.maxX ? point.x + gap : point.x - size.width - gap
        return CGPoint(x: min(max(x, area.minX), area.maxX - size.width).rounded(),
                       y: min(max(useAbove ? above : below, area.minY), top - size.height).rounded())
    }
}

private final class InputCaretPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let icon = NSImageView()
    private var displayed: InputCaretBadge?

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: InputCaretGeometry.panelSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        hasShadow = true
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
                              .canJoinAllApplications]
        contentView = icon
    }

    func updateBadge() {
        let badge = InputCaretBadge(
            simplified: UserDefaults.standard.bool(forKey: "ChineseConversionEnabled"),
            capsLock: CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift))
        guard badge != displayed else { return }
        displayed = badge
        icon.image = badge.image()
    }

    func present(at origin: CGPoint) {
        updateBadge()
        let position = InputCaretGeometry.panelOrigin(origin)
        if frame.origin != position { setFrameOrigin(position) }
        if !isVisible { orderFrontRegardless() }
    }
}

struct InputCaretBadge: Equatable {
    let simplified: Bool
    let capsLock: Bool

    func image() -> NSImage {
        NSImage(size: InputCaretGeometry.panelSize, flipped: false) { _ in
            let bounds = InputCaretGeometry.artwork
            func color(_ rgb: Int) -> NSColor {
                NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                        blue: CGFloat(rgb & 255) / 255, alpha: 1)
            }
            func layer(_ inset: CGFloat, _ radius: CGFloat, _ first: Int, _ last: Int) {
                let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                                        xRadius: radius, yRadius: radius)
                NSGradient(starting: color(first), ending: color(last))?.draw(in: path, angle: -90)
            }
            layer(0.5, 9, 0x323B57, 0x141C30)
            layer(2, 7.5, simplified ? 0xAAE1FF : 0xC9C0FF, simplified ? 0x6CB9FF : 0x9989FB)
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let font = NSFont(name: "PingFangTC-Semibold", size: 17) ?? .systemFont(ofSize: 17, weight: .semibold)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: simplified ? "简" : "繁", attributes: [.font: font, .foregroundColor: color(0x132038)]))
            let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: bounds.midX - box.midX, y: bounds.midY - box.midY)
            CTLineDraw(line, context)
            context.restoreGState()
            if capsLock {
                color(0x00F000).setFill()
                NSBezierPath(ovalIn: CGRect(x: 0, y: bounds.maxY - 8, width: 13, height: 13)).fill()
            }
            return true
        }
    }
}

/// The host needs only visibility, never the position or the identity of the client.
struct InputCaretStatus {
    static let channel = Notification.Name("com.jerming.KanaBopoA.engine.caret")
    private var visible: Bool?
    private var nextHeartbeat = ContinuousClock.now
    private var failures = 0

    mutating func message(visible value: Bool, now: ContinuousClock.Instant = .now) -> String? {
        if value { failures = 0 }
        guard value != visible || (value && now >= nextHeartbeat) else { return nil }
        visible = value
        nextHeartbeat = now + .milliseconds(900)
        return value ? "visible" : "unavailable"
    }

    mutating func retryDelay() -> TimeInterval? {
        guard failures < 2 else { return nil }
        failures += 1
        return failures == 1 ? 0.20 : 0.35
    }
}

/// One slow request stops explicit IMK polling until a new activation. Frames
/// already returned by the normal keyboard handler remain usable.
struct InputCaretPolling {
    static let limit = Duration.milliseconds(50)
    private(set) var enabled = true

    mutating func observe(_ duration: Duration) {
        if duration >= Self.limit { enabled = false }
    }
}

@MainActor
final class InputCaret {
    private static weak var current: InputCaret?
    private var cursorIndex = 0
    private let notify: (String) -> Void
    private var client: (@MainActor () -> IMKTextInput?)?
    private var panel: InputCaretPanel?
    private var pending: Timer?
    private var tracking: Timer?
    private var retry: Timer?
    private var status = InputCaretStatus()
    private var polling = InputCaretPolling()
    private var revision: UInt = 0
    private var reading = false
    private var owner: pid_t?
    private var nextRead = ContinuousClock.now
    private var mouse = CGPoint.zero

    init(notify: @escaping (String) -> Void = { state in
        DistributedNotificationCenter.default().postNotificationName(
            InputCaretStatus.channel, object: state, userInfo: nil, deliverImmediately: true)
    }) {
        self.notify = notify
    }

    func activate(_ client: (@MainActor () -> IMKTextInput?)?) {
        // Two controllers can activate before the previous session deactivates.
        let previous = Self.current
        Self.current = nil
        previous?.stop()
        Self.current = self
        cursorIndex = 0
        status = InputCaretStatus()
        polling = InputCaretPolling()
        guard let client else { report(false); return }
        self.client = client
        refresh()
    }

    func deactivate() {
        guard Self.current === self else { return }
        stop()
        Self.current = nil
    }

    private func stop() {
        revision &+= 1
        client = nil
        owner = nil
        hide()
    }

    private func hide() {
        retry?.invalidate()
        retry = nil
        pending?.invalidate()
        pending = nil
        tracking?.invalidate()
        tracking = nil
        if panel?.isVisible == true { panel?.orderOut(nil) }
        report(false)
    }

    private func report(_ visible: Bool) {
        guard Self.current === self, let state = status.message(visible: visible) else { return }
        notify(state)
    }

    private func missingPosition() {
        hide()
        guard polling.enabled, let delay = status.retryDelay() else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.readPosition() }
        }
        retry = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // The keyboard, candidate and tooltip callbacks already have a rectangle.
    // Discard pending polls. Do not call back into the client for a key event.
    func received(_ rect: CGRect, cursorIndex: Int) {
        guard Self.current === self else { return }
        revision &+= 1
        self.cursorIndex = cursorIndex
        retry?.invalidate()
        retry = nil
        pending?.invalidate()
        pending = nil
        guard allowed(),
              let point = InputCaretGeometry.origin(
                  rect, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
        else { hide(); return }
        present(at: point)
    }

    private func allowed() -> Bool {
        guard Self.current === self, !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              owner == nil || owner == pid,
              !NSRunningApplication.runningApplications(withBundleIdentifier: SwitcherAction.domain).isEmpty,
              SwitcherAction.caret.checked() == true else { return false }
        owner = pid
        return true
    }

    // Activate and poll only from the main run loop, after the input callback.
    // Always obtain the controller's current client instead of caching a proxy.
    func refresh(cursorIndex: Int? = nil) {
        guard Self.current === self, client != nil else { return }
        if let cursorIndex { self.cursorIndex = cursorIndex }
        guard pending == nil, !reading else { return }
        guard polling.enabled else {
            if allowed() { panel?.updateBadge() } else { hide() }
            return
        }
        retry?.invalidate()
        retry = nil
        let timer = Timer(timeInterval: 0.035, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.readPosition() }
        }
        pending = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func readPosition() {
        pending = nil
        retry = nil
        guard Self.current === self, !reading else { return }
        guard polling.enabled, allowed() else { hide(); return }
        reading = true
        defer { reading = false }
        let token = revision
        let screens = NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
        let start = ContinuousClock.now
        guard let proxy = client?() else { missingPosition(); return }
        let point = InputCaretGeometry.position(cursorIndex: cursorIndex, screens: screens) { offset in
            guard token == revision, ContinuousClock.now - start < InputCaretPolling.limit,
                  !IsSecureEventInputEnabled() else { return nil }
            var rect = CGRect.zero
            _ = proxy.attributes(forCharacterIndex: offset, lineHeightRectangle: &rect)
            return rect
        }
        guard Self.current === self, revision == token else { return }
        polling.observe(ContinuousClock.now - start)
        guard polling.enabled, allowed() else { hide(); return }
        guard let point else { missingPosition(); return }
        present(at: point)
    }

    private func present(at origin: CGPoint) {
        let window = panel ?? InputCaretPanel()
        panel = window
        window.present(at: origin)
        guard window.isVisible else { missingPosition(); return }
        report(true)
        nextRead = ContinuousClock.now + .milliseconds(900)
        guard tracking == nil else { return }
        mouse = NSEvent.mouseLocation
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.tick()
            }
        }
        tracking = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        guard client != nil, panel?.isVisible == true, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == owner else { hide(); return }
        // Caps Lock can change while the cursor is stationary, even after a
        // slow IMK client disabled geometry polling for this session.
        panel?.updateBadge()
        report(true)
        guard polling.enabled else { return }
        let point = NSEvent.mouseLocation
        if point != mouse {
            mouse = point
            nextRead = min(nextRead, ContinuousClock.now + .milliseconds(150))
        }
        if ContinuousClock.now >= nextRead { refresh() }
    }
}
