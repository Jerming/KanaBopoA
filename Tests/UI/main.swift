import AppKit
import Carbon

func run(_ seconds: Double) {
    let until = Date().addingTimeInterval(seconds)
    while until.timeIntervalSinceNow > 0 {
        if let event = NSApp.nextEvent(matching: .any, until: until, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        NSApp.updateWindows()
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
app.applicationIconImage = NSImage(contentsOfFile: "Artwork/AppIcon.icns")!
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func capture(_ name: String, _ view: NSView) {
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let r = view.bounds
    guard let rep = view.bitmapImageRepForCachingDisplay(in: r) else { fatalError("no image") }
    view.cacheDisplay(in: r, to: rep)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: output.appendingPathComponent(name + ".png"))
}
let choices = [
    InputChoice(id: "com.apple.keylayout.US", name: "U.S.", symbol: "英"),
    InputChoice(id: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", name: "Hiragana", symbol: "日"),
    InputChoice(id: "org.openvanilla.inputmethod.McBopomofo.McBopomofo.Bopomofo", name: "McBopomofo", symbol: "注"),
]
var active: String? = choices[1].id
let modeLock = NSLock()
var storedMode: Bool? = false
var mode: Bool? {
    get { modeLock.withLock { storedMode } }
    set { modeLock.withLock { storedMode = newValue } }
}
var conversionRequests: [Bool] = []
let mock = InputEngine(
    backend: .init(
        enabledSources: { choices }, currentID: { active },
        select: {
            active = $0
            return true
        }, readSimplified: { mode },
        setSimplified: { value in
            conversionRequests.append(value)
            mode = value
            return true
        }))
let domain = "local.KanaBopoA.Tests." + UUID().uuidString
let storage = UserDefaults(suiteName: domain)!
defer { storage.removePersistentDomain(forName: domain) }
storage.set(false, forKey: "tray")
storage.set(true, forKey: "mcIntegration")
let model = AppModel(storage: storage, engine: mock)
let controller = AppDelegate()
controller.configure(model, testing: true)
let hud = controller.hud!
run(0.15)
precondition(!hud.panel.canBecomeKey && !hud.panel.canBecomeMain)
precondition(hud.panel.collectionBehavior.contains(.canJoinAllSpaces))
precondition(hud.panel.collectionBehavior.contains(.fullScreenAuxiliary))
precondition(model.info.letter == "あ" && model.info.conversion == "繁")
let initial = hud.panel.frame
let menu = NSMenu()
controller.fill(menu)
precondition(menu.items.compactMap { $0.representedObject as? String }.count >= 3)
func click(_ x: CGFloat) {
    // Dispatch through AppKit so window targeting and hit testing are exercised too.
    let point = NSPoint(x: x, y: hud.badge.bounds.midY)
    let panel = hud.panel
    precondition(!panel.ignoresMouseEvents && panel.isVisible)
    precondition(hud.badge.superview?.hitTest(point) === hud.badge)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let e = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0)!
        app.postEvent(e, atStart: false)
    }
    run(0.09)
}
capture("jp", hud.badge)
click(22)
precondition(model.info.letter == "ㄅ" && model.info.conversion == "繁")
capture("tc", hud.badge)
precondition(conversionRequests.isEmpty)
// Primary clicks on the right half toggle the mode without cycling sources.
click(80)
precondition(model.info.letter == "ㄅ" && model.info.conversion == "简")
click(80)
precondition(model.info.letter == "ㄅ" && model.info.conversion == "繁")
precondition(conversionRequests == [true, false])
for i in 0...2 {
    let w = SettingsWindow(model, page: i)
    w.window!.setFrameOrigin(NSPoint(x: -5700, y: -5700))
    w.window!.appearance = NSAppearance(named: i == 0 ? .aqua : .darkAqua)
    w.window!.orderFrontRegardless()
    run(0.32)
    capture("settings\(i)", w.window!.contentView!)
    w.close()
}
click(80)
precondition(model.info.conversion == "简")
capture("sc", hud.badge)
click(23)
precondition(model.info.letter == "A" && model.info.conversion == "简")
precondition(initial == hud.panel.frame)
capture("en", hud.badge)
// Toggling from an English source also selects McBopomofo.
click(80)
precondition(active == choices[2].id && model.info.letter == "ㄅ" && model.info.conversion == "繁")
precondition(conversionRequests == [true, false, true, false])
click(80)
click(23)
precondition(model.info.letter == "A" && model.info.conversion == "简")
model.prefs.theme = .paper
click(23)
precondition(model.info.letter == "あ")
capture("light", hud.badge)
model.prefs.sizeIndex = 2
precondition(hud.panel.frame.width == 129)
model.prefs.opacity = 0.65
precondition(abs(hud.panel.alphaValue - 0.65) < 0.01)
model.prefs.locked = true
let prior = model.info.simplified
for size in [0, 1, 2] {
    model.prefs.sizeIndex = size
    let right = hud.badge.bounds.width * 79 / 104
    click(right)
    precondition(model.info.letter == "ㄅ" && model.info.simplified != prior)
    click(right)
    precondition(model.info.simplified == prior)
}
let beforeDisable = conversionRequests
model.setIntegration(false)
run(0.1)
precondition(!model.keyAvailable(3) && !model.keyAvailable(4))
precondition(model.info.simplified == nil && model.keyAvailable(1) && model.keyAvailable(2))
var setup = false
model.onIntegrationSettings = { setup = true }
click(hud.badge.bounds.width * 79 / 104)
precondition(setup && beforeDisable == conversionRequests)
precondition(!Preferences(storage).mcIntegration)
let saved = Preferences(storage)
precondition(saved.sizeIndex == 2 && saved.locked && saved.theme == .paper)
precondition(
    Placement.clamp(
        .init(x: -800, y: 2000), size: .init(width: 104, height: 46),
        to: .init(x: 0, y: 0, width: 1920, height: 1080)) == .init(x: 4, y: 1030))
let keyIcon = KeyArt.trayIcon()
try! NSBitmapImageRep(data: keyIcon.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(
    to: output.appendingPathComponent("tray.png"))
model.stop()
hud.panel.orderOut(nil)
print(
    "PASS • app menu, source and conversion clicks, persistent badge dimensions, あ → ㄅ → A → あ, settings & bounds"
)
