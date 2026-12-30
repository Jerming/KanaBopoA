import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable, Codable {
    let keyCode: UInt32
    let modifiers: UInt32

    // Physical key labels stay stable as the selected input source changes.
    private static let labels: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9", kVK_Space: "Space",
        kVK_ANSI_Grave: "`", kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",",
        kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
    ]

    private static let flags: [(NSEvent.ModifierFlags, Int, String)] = [
        (.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
        (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
    ]

    static let direct = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4].map {
        Shortcut(keyCode: UInt32($0), modifiers: UInt32(kEventKeyModifierFnMask))
    }

    var display: String {
        if let index = Self.direct.firstIndex(of: self) { return "Fn + \(index+1)" }
        let prefix = Self.flags.compactMap { _, bit, symbol in
            modifiers & UInt32(bit) != 0 ? symbol : nil
        }.joined()
        return prefix + (Self.labels[Int(keyCode)] ?? "?")
    }

    // The focused recorder forwards only its own keyDown events.
    static func from(_ event: NSEvent) -> Shortcut? {
        guard event.type == .keyDown, !event.isARepeat,
            !event.modifierFlags.contains(.function)
        else { return nil }
        var mask: UInt32 = 0
        for (flag, bit, _) in flags where event.modifierFlags.contains(flag) {
            mask |= UInt32(bit)
        }
        let shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: mask)
        return shortcut.isAllowed ? shortcut : nil
    }

    var isSafeCombination: Bool {
        if Self.direct.contains(self) { return true }
        let mask = Int(modifiers)
        guard Self.labels[Int(keyCode)] != nil,
            mask & ~(controlKey | optionKey | shiftKey | cmdKey) == 0,
            mask & (controlKey | cmdKey) != 0, mask.nonzeroBitCount >= 2
        else { return false }
        // Keep the standard input source and Spotlight keys free even when disabled.
        if keyCode == kVK_Space && (mask == (controlKey | optionKey) || mask == (cmdKey | optionKey)) {
            return false
        }
        if keyCode == kVK_ANSI_G && mask == (controlKey | cmdKey) { return false }  // McBopomofo
        if keyCode == kVK_ANSI_Q && mask & cmdKey != 0 { return false }  // Lock, logout, quit
        return true
    }

    fileprivate var isAllowed: Bool {
        guard isSafeCombination else { return false }
        // Check customized macOS shortcuts both when recording and when restoring a saved key.
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
            let entries = list?.takeRetainedValue() as? [[String: Any]]
        else { return false }
        return !entries.contains { entry in
            entry[kHISymbolicHotKeyEnabled as String] as? Bool == true
                && entry[kHISymbolicHotKeyCode as String] as? UInt32 == keyCode
                && entry[kHISymbolicHotKeyModifiers as String] as? UInt32 == modifiers
        }
    }
}

/// Main-thread only. Carbon delivers just the registered combination.
final class GlobalShortcut {
    var onTrigger: (() -> Void)?

    private static let signature: OSType = 0x5453_4D69  // TSMi
    private static var nextID: UInt32 = 0
    private var handler: EventHandlerRef?
    private var active: (shortcut: Shortcut, ref: EventHotKeyRef, id: UInt32)?
    private var pressed = false

    @discardableResult
    func set(_ shortcut: Shortcut?) -> Bool {
        if shortcut == active?.shortcut { return true }
        guard let shortcut else {
            if let active, UnregisterEventHotKey(active.ref) != noErr { return false }
            active = nil
            pressed = false
            return true
        }
        guard shortcut.isAllowed, installHandler() else { return false }

        // Register first so a conflicting replacement never costs the user their previous key.
        Self.nextID &+= 1
        let id = EventHotKeyID(signature: Self.signature, id: Self.nextID)
        var ref: EventHotKeyRef?
        guard
            RegisterEventHotKey(
                shortcut.keyCode, shortcut.modifiers, id,
                GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive),
                &ref) == noErr, let ref
        else { return false }
        if let active, UnregisterEventHotKey(active.ref) != noErr {
            UnregisterEventHotKey(ref)
            return false
        }
        active = (shortcut, ref, id.id)
        pressed = false
        return true
    }

    private func installHandler() -> Bool {
        if handler != nil { return true }
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        return InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
                var key = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                    key.signature == GlobalShortcut.signature, key.id == owner.active?.id
                else {
                    return OSStatus(eventNotHandledErr)
                }
                if GetEventKind(event) == kEventHotKeyReleased {
                    owner.pressed = false
                } else if !owner.pressed {
                    owner.pressed = true
                    owner.onTrigger?()
                }
                return noErr
            }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
    }

    deinit {
        if let active { UnregisterEventHotKey(active.ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
