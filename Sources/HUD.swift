import AppKit
import CoreText

extension NSColor {
    convenience init(rgb: Int, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
}

enum KeyArt {
    static let canvas = NSSize(width: 104, height: 46)
    static func tone(_ symbol: String) -> (Int, Int) {
        switch symbol {
        case "あ": return (0xAAFAEA, 0x54DFD2)
        case "ㄅ": return (0xC9C0FF, 0x9989FB)
        default: return (0xFFE6A5, 0xFFAF6E)
        }
    }
    static func drawText(_ text: String, center: CGPoint, font: NSFont, color: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.textMatrix = .identity
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: color]))
        let box = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        ctx.textPosition = CGPoint(x: center.x - box.midX, y: center.y - box.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    static func font(for text: String, size: CGFloat) -> NSFont {
        if text == "あ" {
            return NSFont(name: "HiraginoSans-W6", size: size) ?? .systemFont(ofSize: size, weight: .bold)
        }
        if text == "A" { return .systemFont(ofSize: size, weight: .bold) }
        return NSFont(name: "PingFangTC-Semibold", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
    }
    static func rounded(_ r: CGRect, _ radius: CGFloat, _ first: NSColor, _ last: NSColor) {
        let outline = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGradient(starting: first, ending: last)?.draw(in: outline, angle: -90)
    }
    // Uses a constant layout for every source. No resizing when the glyph changes.
    static func draw(_ value: BadgeInfo, dark: Bool, hover: Int = -1, pressed: Int = -1) {
        let frame = CGRect(origin: .zero, size: canvas).insetBy(dx: 0.5, dy: 0.5)
        let base = NSBezierPath(roundedRect: frame, xRadius: 15, yRadius: 15)
        rounded(frame, 15, NSColor(rgb: dark ? 0x293048 : 0xFFFFFF), NSColor(rgb: dark ? 0x161C2E : 0xEDF0FA))
        (dark ? NSColor.white.withAlphaComponent(0.22) : NSColor(rgb: 0x394267, alpha: 0.18)).setStroke()
        base.lineWidth = 1
        base.stroke()
        let colors = tone(value.letter)
        let tile = CGRect(x: 5, y: 5, width: 39, height: 36)
        let factor: CGFloat = pressed == 0 ? 0.85 : 1
        rounded(tile, 10, NSColor(rgb: colors.0, alpha: factor), NSColor(rgb: colors.1, alpha: factor))
        if hover == 0 {
            NSColor.white.withAlphaComponent(0.13).setFill()
            NSBezierPath(roundedRect: tile, xRadius: 10, yRadius: 10).fill()
        }
        let size: CGFloat = value.letter.count > 1 ? 15 : (value.letter == "A" ? 25 : 24)
        drawText(
            value.letter, center: CGPoint(x: 24.5, y: 23), font: font(for: value.letter, size: size),
            color: NSColor(rgb: 0x17243B))
        let ink = NSColor(rgb: dark ? 0xF4F5FF : 0x17243B)
        if hover == 1 || pressed == 1 {
            ink.withAlphaComponent(pressed == 1 ? 0.18 : 0.09).setFill()
            NSBezierPath(roundedRect: CGRect(x: 59, y: 5, width: 40, height: 36), xRadius: 10, yRadius: 10).fill()
        }
        ink.withAlphaComponent(hover == 2 ? 0.7 : 0.32).setFill()
        for x in [49, 53] {
            for y in [18, 22, 26] {
                NSBezierPath(ovalIn: CGRect(x: x, y: y, width: 2, height: 2)).fill()
            }
        }
        let modeInk = value.simplified == true ? NSColor(rgb: dark ? 0xFFCA88 : 0xA44406) : ink
        drawText(
            value.conversion, center: CGPoint(x: 79, y: 23), font: font(for: value.conversion, size: 22),
            color: modeInk)
    }
    static func picture(_ value: BadgeInfo, dark: Bool) -> NSImage {
        NSImage(size: canvas, flipped: false) { _ in
            draw(value, dark: dark)
            return true
        }
    }
    static func trayIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 42, height: 18), flipped: false) { _ in
            for (s, x) in zip(["あ", "ㄅ", "A"], [7.0, 21.0, 35.0]) {
                drawText(
                    s, center: CGPoint(x: x, y: 9), font: font(for: s, size: s == "A" ? 13 : 13.5), color: .black)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "あㄅA 輸入切換"
        return image
    }
}

enum Placement {
    static func clamp(_ origin: CGPoint, size: CGSize, to area: CGRect) -> CGPoint {
        let a = area.insetBy(dx: 4, dy: 4)
        return CGPoint(
            x: max(a.minX, min(a.maxX - size.width, origin.x)).rounded(),
            y: max(a.minY, min(a.maxY - size.height, origin.y)).rounded())
    }
    static func defaultPoint(_ size: CGSize, _ visible: CGRect) -> CGPoint {
        clamp(
            CGPoint(x: visible.maxX - size.width - 26, y: visible.maxY - size.height - 42), size: size, to: visible
        )
    }
    static func region(_ point: CGPoint, _ size: CGSize) -> Int {
        let x = point.x * 104 / max(size.width, 1)
        return x < 46 ? 0 : (x > 58 ? 1 : 2)
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init(_ size: CGSize) {
        super.init(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        hasShadow = true
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .statusBar
        collectionBehavior = [
            .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .canJoinAllApplications,
        ]
        animationBehavior = .none
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        isExcludedFromWindowsMenu = true
    }
}

final class BadgeView: NSView {
    let model: AppModel
    var onMenu: ((NSEvent) -> Void)?
    var didMove: (() -> Void)?
    private var hover = -1 { didSet { if hover != oldValue { needsDisplay = true } } }
    private var pressed = -1 { didSet { needsDisplay = true } }
    private var startPoint = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private var dragged = false
    private var tracker: NSTrackingArea?
    init(_ model: AppModel) {
        self.model = model
        super.init(frame: CGRect(origin: .zero, size: KeyArt.canvas))
        toolTip = "點左側切換輸入法，點右側設定或切換小麥繁簡。拖曳移動，右鍵開啟選單。"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("左側切換輸入法，右側設定或切換小麥繁簡。右鍵開啟設定選單。")
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "切換小麥繁簡") { [weak self] in
                guard let self else { return false }
                self.model.toggleConversion()
                return true
            }
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        model.next()
        return true
    }
    override func updateTrackingAreas() {
        if let tracker { removeTrackingArea(tracker) }
        let t = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(t)
        tracker = t
        super.updateTrackingAreas()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.scaleBy(x: bounds.width / 104, y: bounds.height / 46)
        KeyArt.draw(
            model.info, dark: model.prefs.theme.dark(in: effectiveAppearance), hover: hover, pressed: pressed)
        ctx.restoreGState()
    }
    private func zone(_ e: NSEvent) -> Int {
        Placement.region(convert(e.locationInWindow, from: nil), bounds.size)
    }
    override func mouseMoved(with e: NSEvent) {
        hover = zone(e)
        if hover == 2 {
            if model.prefs.locked { NSCursor.arrow.set() } else { NSCursor.openHand.set() }
        } else {
            NSCursor.pointingHand.set()
        }
    }
    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseExited(with e: NSEvent) {
        hover = -1
        NSCursor.arrow.set()
    }
    override func rightMouseDown(with e: NSEvent) { onMenu?(e) }
    override func mouseDown(with e: NSEvent) {
        if e.modifierFlags.contains(.control) {
            onMenu?(e)
            return
        }
        startPoint = NSEvent.mouseLocation
        startOrigin = window?.frame.origin ?? .zero
        dragged = false
        pressed = zone(e)
    }
    override func mouseDragged(with e: NSEvent) {
        guard pressed >= 0 else { return }
        let mouse = NSEvent.mouseLocation
        let x = mouse.x - startPoint.x
        let y = mouse.y - startPoint.y
        if !dragged && hypot(x, y) < 3 { return }
        dragged = true
        guard !model.prefs.locked, let win = window else { return }
        NSCursor.closedHand.set()
        let pos = NSPoint(x: startOrigin.x + x, y: startOrigin.y + y)
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? win.screen ?? NSScreen.main
        if let screen { win.setFrameOrigin(Placement.clamp(pos, size: bounds.size, to: screen.visibleFrame)) }
    }
    override func mouseUp(with e: NSEvent) {
        let old = pressed
        pressed = -1
        guard old >= 0 else { return }
        if dragged {
            if !model.prefs.locked { didMove?() } else { model.onFlash?("已鎖定位置") }
            dragged = false
            NSCursor.arrow.set()
            return
        }
        guard zone(e) == old && bounds.contains(convert(e.locationInWindow, from: nil)) else { return }
        switch old {
        case 0 where model.prefs.clickSwitch: model.next()
        case 1: model.toggleConversion()
        default: onMenu?(e)
        }
    }
}

final class HUD {
    let model: AppModel
    let panel = FloatingPanel(KeyArt.canvas)
    let badge: BadgeView
    private var toast: FloatingPanel?
    private var dismissal: DispatchWorkItem?
    private var initialized = false
    private var screenObserver: NSObjectProtocol?
    init(_ model: AppModel) {
        self.model = model
        badge = BadgeView(model)
        panel.contentView = badge
        badge.didMove = { [weak self] in self?.savePosition() }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.layout(force: true)
        }
    }
    deinit { if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) } }
    func update() {
        badge.setAccessibilityLabel(model.info.accessibility)
        badge.needsDisplay = true
    }
    private func savePosition() {
        let o = panel.frame.origin
        model.storage.set([o.x, o.y], forKey: "origin")
    }
    func resetPosition() {
        model.storage.removeObject(forKey: "origin")
        initialized = false
        layout(force: true)
        if model.prefs.showHUD { panel.orderFrontRegardless() }
    }
    func layout(force: Bool = false) {
        let scale = model.prefs.scale
        let size = NSSize(width: (104 * scale).rounded(), height: (46 * scale).rounded())
        panel.alphaValue = model.prefs.opacity
        if force || !initialized || panel.frame.size != size {
            var pos: CGPoint?
            if initialized {
                pos = CGPoint(x: panel.frame.midX - size.width / 2, y: panel.frame.midY - size.height / 2)
            } else if let arr = model.storage.array(forKey: "origin") as? [Double], arr.count == 2 {
                pos = CGPoint(x: arr[0], y: arr[1])
            }
            let home = pos.flatMap { p in
                NSScreen.screens.first {
                    $0.frame.contains(CGPoint(x: p.x + size.width / 2, y: p.y + size.height / 2))
                }
            }
            guard let screen = home ?? NSScreen.main ?? NSScreen.screens.first else { return }
            let area = screen.visibleFrame
            let origin =
                home == nil ? Placement.defaultPoint(size, area) : Placement.clamp(pos!, size: size, to: area)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            if initialized && !force { savePosition() }
            initialized = true
        }
        update()
    }
    func show() {
        layout(force: true)
        syncVisibility()
    }
    func syncVisibility() {
        if model.prefs.showHUD {
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else {
            panel.orderOut(nil)
            dismissal?.cancel()
            toast?.orderOut(nil)
            toast = nil
        }
    }
    func flash(_ text: String) {
        guard model.prefs.showHUD else { return }
        dismissal?.cancel()
        toast?.orderOut(nil)
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 26, height: 34)
        let win = FloatingPanel(size)
        win.ignoresMouseEvents = true
        let box = NSView(frame: CGRect(origin: .zero, size: size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(rgb: 0x191E31).cgColor
        box.layer?.cornerRadius = 12
        label.setFrameOrigin(NSPoint(x: 13, y: round((34 - label.frame.height) / 2)))
        box.addSubview(label)
        win.contentView = box
        let f = panel.frame
        let area = panel.screen?.visibleFrame ?? f
        let y = f.minY - 44 > area.minY ? f.minY - 42 : f.maxY + 8
        win.setFrameOrigin(Placement.clamp(CGPoint(x: f.midX - size.width / 2, y: y), size: size, to: area))
        toast = win
        win.orderFrontRegardless()
        let close = DispatchWorkItem { [weak self] in
            self?.toast?.orderOut(nil)
            self?.toast = nil
        }
        dismissal = close
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: close)
    }
}
