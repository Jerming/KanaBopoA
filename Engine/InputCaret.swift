import AppKit
import Carbon
import InputMethodKit

/// Use the inline offset already passed to setMarkedText. The optional
/// document-access APIs can return NSNotFound even when the caret is available.
enum InputCaretGeometry {
    // Coordinates include the host panel's fixed transparent margins.
    static let artwork = CGRect(x: 2, y: 0, width: 34, height: 30)
    static let size = artwork.size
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

/// Only publish panel placement. A stationary caret renews its position
/// periodically so a restarted host can recover without another keystroke.
struct InputCaretStatus {
    private(set) var origin: CGPoint?
    private var lastOwner: pid_t?
    private var nextHeartbeat = ContinuousClock.now
    private var failures = 0

    mutating func publish(_ point: CGPoint?, owner: pid_t, now: ContinuousClock.Instant = .now,
                          send: (CGPoint?, pid_t) -> Void) {
        if point != nil { failures = 0 }
        guard point != origin || owner != lastOwner || (point != nil && now >= nextHeartbeat) else { return }
        origin = point
        lastOwner = owner
        nextHeartbeat = now + .milliseconds(900)
        send(origin.map(InputCaretGeometry.panelOrigin), owner)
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
    private let frontmost: () -> pid_t?
    private let send: (CGPoint?, pid_t) -> Void
    private var client: (@MainActor () -> IMKTextInput?)?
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

    init(frontmost: @escaping () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier },
         send: @escaping (CGPoint?, pid_t) -> Void = { point, pid in
             CaretPositionChannel.send(point, owner: pid)
         }) {
        self.frontmost = frontmost
        self.send = send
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
        guard let client else { report(nil); return }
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
        hide()
        owner = nil
    }

    private func hide() {
        retry?.invalidate()
        retry = nil
        pending?.invalidate()
        pending = nil
        tracking?.invalidate()
        tracking = nil
        report(nil)
    }

    private func report(_ origin: CGPoint?) {
        guard Self.current === self, let pid = owner ?? frontmost() else { return }
        status.publish(origin, owner: pid, send: send)
    }

    private func missingPosition() {
        // Keep the last valid frame during this client's bounded retries.
        // A lost client or deactivation still relinquishes ownership at once.
        guard polling.enabled, let delay = status.retryDelay() else { hide(); return }
        if status.origin == nil { report(nil) }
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
        guard allowed() else { hide(); return }
        guard let point = InputCaretGeometry.origin(
            rect, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
        else { missingPosition(); return }
        track(point)
    }

    private func allowed() -> Bool {
        guard Self.current === self, !IsSecureEventInputEnabled(),
              let pid = frontmost(),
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
            if !allowed() { hide() }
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
        guard let proxy = client?() else { hide(); missingPosition(); return }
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
        track(point)
    }

    private func track(_ origin: CGPoint) {
        report(origin)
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
        guard client != nil, let origin = status.origin, !IsSecureEventInputEnabled(),
              frontmost() == owner else { hide(); return }
        guard retry == nil else { return }
        report(origin)
        guard polling.enabled else { return }
        let point = NSEvent.mouseLocation
        if point != mouse {
            mouse = point
            nextRead = min(nextRead, ContinuousClock.now + .milliseconds(150))
        }
        if ContinuousClock.now >= nextRead { refresh() }
    }
}
