import Carbon.HIToolbox
import Foundation

func key(_ code: Int, _ modifiers: Int) -> Shortcut {
    Shortcut(keyCode: UInt32(code), modifiers: UInt32(modifiers))
}

for invalid in [
    key(kVK_Space, controlKey), key(kVK_Space, optionKey | controlKey),
    key(kVK_Space, cmdKey), key(kVK_Space, optionKey | cmdKey),
    key(kVK_ANSI_G, cmdKey | controlKey), key(kVK_ANSI_Q, controlKey | cmdKey),
    key(kVK_ANSI_Q, shiftKey | cmdKey), key(kVK_Return, cmdKey | optionKey),
    key(kVK_ANSI_D, 0), key(kVK_ANSI_D, shiftKey), key(kVK_ANSI_D, cmdKey),
    key(kVK_ANSI_D, optionKey | shiftKey), key(kVK_ANSI_D, optionKey | cmdKey | (1 << 17)),
    key(kVK_Function, controlKey | optionKey), key(Int(UInt32.max), Int(UInt32.max)),
] {
    precondition(!invalid.isSafeCombination)
}

let labels = [
    (key(kVK_ANSI_G, controlKey | optionKey), "⌃⌥G"),
    (key(kVK_ANSI_Y, controlKey | optionKey | shiftKey | cmdKey), "⌃⌥⇧⌘Y"),
    (key(kVK_ANSI_5, optionKey | cmdKey), "⌥⌘5"),
    (key(kVK_ANSI_Period, shiftKey | cmdKey), "⇧⌘."),
    (key(kVK_Space, controlKey | shiftKey), "⌃⇧Space"),
]
for (item, expected) in labels {
    precondition(item.isSafeCombination)
    precondition(item.display == expected)
    let restored = try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(item))
    precondition(restored == item)
}

let supported = (0...127).map { key($0, controlKey | optionKey) }.filter { $0.display.last != "?" }
precondition(Set(supported.map(\.display)).count == 48)
precondition(GlobalShortcut().set(nil))
print("PASS • 48 labels, modifier order, policy, Codable, disabled state")
for i in 0..<4 {
    let hotkey = Shortcut.direct[i]
    precondition(hotkey.isSafeCombination && hotkey.modifiers == UInt32(kEventKeyModifierFnMask))
    precondition(hotkey.display == "Fn + " + String(i + 1))
    precondition(!Shortcut(keyCode: hotkey.keyCode, modifiers: 0).isSafeCombination)
}
print("PASS • Fn-only modifier, plain digits excluded")
