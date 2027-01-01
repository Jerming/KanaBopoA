import AppKit
import IOKit.hidsystem
import os

/// Read and write the same lock. A pointer event's modifier snapshot can be
/// older than the last click, particularly when it came from another device.
enum CapsLockSwitch {
    static let caretRect = CGRect(x: 0, y: 22, width: 13, height: 13)
    private static let connection = OSAllocatedUnfairLock(initialState: io_connect_t(0))
    private static let selector = Int32(kIOHIDCapsLockState)

    static func draw(in rect: CGRect, isOn: Bool) {
        guard isOn else { return }
        NSColor(srgbRed: 0, green: 240 / 255, blue: 0, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect).fill()
    }

    // Both panels poll while visible. Reuse the connection, dropping it on
    // failure so the next read can reconnect after a service restart.
    private static func withLockState(_ action: (io_connect_t, Bool) -> Bool) -> Bool {
        connection.withLock { handle in
            if handle == 0 {
                let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
                guard service != 0 else { return false }
                defer { IOObjectRelease(service) }
                guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &handle) == KERN_SUCCESS
                else { handle = 0; return false }
            }
            var current = false
            guard IOHIDGetModifierLockState(handle, selector, &current) == kIOReturnSuccess else {
                IOServiceClose(handle)
                handle = 0
                return false
            }
            return action(handle, current)
        }
    }

    static var isOn: Bool { withLockState { _, current in current } }

    @MainActor static func toggle() {
        let changed = withLockState { handle, current in
            IOHIDSetModifierLockState(handle, selector, !current) == kIOReturnSuccess
        }
        if !changed { NSSound.beep() }
    }
}

/// AppKit tracks the press and release. Neither button takes focus from the editor.
private final class CaretButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, window?.isVisible == true else { return false }
        return sendAction(action, to: target)
    }
    // The image underneath owns all the pixels, including the unlit state.
    override func draw(_ dirtyRect: NSRect) {}
}

class CaretPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    nonisolated static let artwork = CGRect(x: 2, y: 0, width: 34, height: 30)
    private let icon = NSImageView()
    private let glyph = CaretButton(frame: CaretPanel.artwork)
    private let button = CaretButton(frame: CapsLockSwitch.caretRect)
    var onActivateGlyph: () -> Void = {}
    var onToggleCapsLock: () -> Void = { CapsLockSwitch.toggle() }

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isMovableByWindowBackground = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
                              .canJoinAllApplications]
        hasShadow = true
        ignoresMouseEvents = false // The unlit portion is transparent but still interactive.
        let surface = NSView(frame: NSRect(origin: .zero, size: size))
        contentView = surface
        icon.frame = surface.bounds
        icon.setAccessibilityElement(false)
        surface.addSubview(icon)
        glyph.setAccessibilityElement(true)
        glyph.isBordered = false
        glyph.title = ""
        glyph.target = self
        glyph.action = #selector(activateGlyph)
        glyph.setAccessibilityLabel("切換輸入法")
        surface.addSubview(glyph)
        // Add the light last so its entire hit area wins, even when unlit.
        button.isBordered = false
        button.setAccessibilityElement(true)
        button.title = ""
        button.target = self
        button.action = #selector(clicked)
        button.setAccessibilityLabel("Caps Lock")
        surface.addSubview(button)
    }

    @objc private func activateGlyph() {
        guard isVisible else { return }
        onActivateGlyph()
    }

    @objc private func clicked() {
        guard isVisible else { return }
        onToggleCapsLock()
    }

    func setBadge(_ image: NSImage, capsLock: Bool, actionLabel: String = "切換輸入法") {
        icon.image = image
        glyph.setAccessibilityLabel(actionLabel)
        button.toolTip = capsLock ? "關閉 Caps Lock" : "開啟 Caps Lock"
        button.setAccessibilityValue(capsLock ? "開啟" : "關閉")
    }

    func show(at position: CGPoint) {
        if frame.origin != position { setFrameOrigin(position) }
        if !isVisible { orderFrontRegardless() }
    }

    func dismiss() { orderOut(nil) }
}
