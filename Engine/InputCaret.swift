import AppKit
import Carbon
import InputMethodKit

/// The document selection and the inline composition use different coordinate spaces.
enum InputCaretGeometry {
    static let size = CGSize(width: 34, height: 30)

    static func index(selected: NSRange, marked: NSRange) -> Int? {
        guard selected.location >= 0, selected.location != NSNotFound, selected.length == 0 else { return nil }
        // IMK specifies index zero for the current insertion point outside a marked session.
        if marked.location == NSNotFound || marked.length == 0 { return 0 }
        guard marked.location >= 0, marked.length > 0, marked.length != NSNotFound,
              selected.location >= marked.location else { return nil }
        let offset = selected.location - marked.location
        return offset <= marked.length ? offset : nil
    }

    static func origin(_ rect: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> CGPoint? {
        guard rect.origin != .zero, rect.origin.x.isFinite, rect.origin.y.isFinite,
              (0...120).contains(rect.size.width), (1...240).contains(rect.size.height) else { return nil }
        let point = CGPoint(x: rect.minX, y: rect.midY)
        guard let display = screens.first(where: { $0.frame.contains(point) }) else { return nil }
        let area = display.frame.intersection(display.visible).insetBy(dx: 4, dy: 4)
        guard !area.isNull, area.width > size.width, area.height > size.height else { return nil }
        let above = rect.maxY + 5
        let below = rect.minY - size.height - 5
        let useAbove = above + size.height <= area.maxY || below < area.minY
        let gap: CGFloat = useAbove ? 8 : 24
        let x = point.x + size.width + gap <= area.maxX ? point.x + gap : point.x - size.width - gap
        return CGPoint(x: min(max(x, area.minX), area.maxX - size.width).rounded(),
                       y: min(max(useAbove ? above : below, area.minY), area.maxY - size.height).rounded())
    }
}

private final class InputCaretPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let icon = NSImageView()
    private var simplified: Bool?

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: InputCaretGeometry.size),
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

    func present(at origin: CGPoint, simplified value: Bool) {
        if simplified != value {
            simplified = value
            icon.image = Self.image(simplified: value)
        }
        if frame.origin != origin { setFrameOrigin(origin) }
        if !isVisible { orderFrontRegardless() }
    }

    private static func image(simplified: Bool) -> NSImage {
        NSImage(size: InputCaretGeometry.size, flipped: false) { bounds in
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
            return true
        }
    }
}

@MainActor
final class InputCaret {
    private weak var client: IMKTextInput?
    private var panel: InputCaretPanel?
    private var pending: Timer?
    private var tracking: Timer?
    private var owner: pid_t?
    private var nextRead = ContinuousClock.now
    private var mouse = CGPoint.zero

    func activate(_ client: IMKTextInput?) {
        deactivate()
        self.client = client
        refresh()
    }

    func deactivate() {
        client = nil
        owner = nil
        hide()
    }

    private func hide() {
        pending?.invalidate()
        pending = nil
        tracking?.invalidate()
        tracking = nil
        if panel?.isVisible == true { panel?.orderOut(nil) }
    }

    // Defer cross-process IMK calls until the key handler has returned. Coalesce a burst
    // without continually postponing the first update during sustained typing.
    func refresh() {
        guard client != nil, pending == nil else { return }
        let timer = Timer(timeInterval: 0.035, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.readPosition() }
        }
        pending = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func readPosition() {
        defer { pending = nil }
        guard let client, !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              owner == nil || owner == pid,
              !NSRunningApplication.runningApplications(withBundleIdentifier: SwitcherAction.domain).isEmpty,
              SwitcherAction.caret.checked() == true else { hide(); return }
        owner = pid
        guard let index = InputCaretGeometry.index(selected: client.selectedRange(), marked: client.markedRange())
        else { hide(); return }
        var rect = CGRect.zero
        _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
        guard self.client === client, owner == pid, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let origin = InputCaretGeometry.origin(rect, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
        else { hide(); return }
        let window = panel ?? InputCaretPanel()
        panel = window
        window.present(at: origin, simplified: UserDefaults.standard.bool(forKey: "ChineseConversionEnabled"))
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
        guard client != nil, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == owner else { hide(); return }
        let point = NSEvent.mouseLocation
        if point != mouse {
            mouse = point
            nextRead = min(nextRead, ContinuousClock.now + .milliseconds(150))
        }
        if ContinuousClock.now >= nextRead { refresh() }
    }
}
