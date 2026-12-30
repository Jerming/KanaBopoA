import OpenCCBridge

// Exercise both directions with the same objects and dictionaries shipped in the archive.
let bridge = OpenCCBridge.shared
for (traditional, simplified) in [
    ("國", "国"),
    ("繁體中文轉簡體中文", "繁体中文转简体中文"),
    ("小麥注音輸入法", "小麦注音输入法")
] {
    precondition(bridge.convertToSimplified(traditional) == simplified, traditional)
    precondition(bridge.convertToTraditional(simplified) == traditional, simplified)
    print("PASS \(traditional) ↔ \(simplified)")
}
