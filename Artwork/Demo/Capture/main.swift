import AppKit
import QuartzCore
import SwiftUI

// Render SwiftUI text at native Retina scale even on a 1× Mac display.
final class CaptureWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

func settle(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    while end.timeIntervalSinceNow > 0 {
        if let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        NSApp.updateWindows()
    }
}

func capture(_ view: NSView, to url: URL) throws {
    view.layoutSubtreeIfNeeded()
    CATransaction.flush()
    view.displayIfNeeded()
    let bounds = view.bounds
    guard let image = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { throw CocoaError(.fileWriteUnknown) }
    image.size = bounds.size
    view.cacheDisplay(in: bounds, to: image)
    guard let png = image.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: url)
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.finishLaunching()
app.applicationIconImage = NSImage(contentsOfFile: "Artwork/AppIcon.icns")!
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

let zhuyin = InputChoice(
    id: InputChoice.integratedDomain + ".KanaBopoA.Bopomofo",
    name: "小古注音", symbol: "注", bundleID: InputChoice.integratedDomain)
let choices = [
    InputChoice(id: "com.apple.keylayout.US", name: "U.S.", symbol: "英"),
    InputChoice(id: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", name: "Hiragana", symbol: "日"),
    zhuyin,
]
let engine = InputEngine(backend: .init(
    enabledSources: { choices }, currentID: { zhuyin.id }, select: { _ in false },
    readSimplified: { false }, setSimplified: { _ in false },
    integrated: .init(read: { false }, write: { _ in false })))
let domain = "local.guBopomofo.Demo." + UUID().uuidString
let storage = UserDefaults(suiteName: domain)!
storage.setVolatileDomain(["directKeys": true, "mcIntegration": true], forName: UserDefaults.argumentDomain)
let model = AppModel(storage: storage, engine: engine)
model.includesInput = true
model.isUpToDate = true
model.caretTrusted = true
model.start(test: true)
defer { engine.stop() }
settle(0.15)
let typing = MainActor.assumeIsolated {
    let preferences = TypingPreferences(domain: domain)
    precondition(preferences.effectiveUserPhraseLocation == "~/Library/Application Support/KanaBopoA/Engine")
    return preferences
}

let hosting = NSHostingView(rootView: SettingsView(model: model, typing: typing)
    .environment(\.displayScale, 2).environment(\.colorScheme, .dark))
let bounds = NSRect(x: 0, y: 0, width: 767, height: 584)
let panel = CaptureWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
panel.appearance = NSAppearance(named: .darkAqua)
panel.setFrameOrigin(NSPoint(x: -11072, y: -11072))
panel.contentView = hosting
hosting.frame = bounds
settle(0.17)
for (index, page) in SettingsPage.allCases.enumerated() {
    model.settingsPage = page
    settle(0.25)
    try capture(hosting, to: output.appendingPathComponent("settings-\(index).png"))
}
