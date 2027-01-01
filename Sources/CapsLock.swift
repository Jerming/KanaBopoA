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

/// The glyph and light share one nonactivating window. Clicking the glyph
/// must not click the editor underneath it or move its insertion point.
private final class CaretIcon: NSImageView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
}

private final class CapsLockButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // The image underneath owns all the pixels, including the unlit state.
    override func draw(_ dirtyRect: NSRect) {}
}

class CaretPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let icon = CaretIcon()
    private let button = CapsLockButton(frame: CapsLockSwitch.caretRect)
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
        contentView = icon
        button.isBordered = false
        button.title = ""
        button.target = self
        button.action = #selector(clicked)
        button.setAccessibilityLabel("Caps Lock")
        icon.addSubview(button)
    }

    @objc private func clicked() {
        guard isVisible else { return }
        onToggleCapsLock()
    }

    func setBadge(_ image: NSImage, capsLock: Bool) {
        icon.image = image
        button.toolTip = capsLock ? "關閉 Caps Lock" : "開啟 Caps Lock"
        button.setAccessibilityValue(capsLock ? "開啟" : "關閉")
    }

    func show(at position: CGPoint) {
        if frame.origin != position { setFrameOrigin(position) }
        if !isVisible { orderFrontRegardless() }
    }

    func dismiss() { orderOut(nil) }
}
