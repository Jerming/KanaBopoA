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
precondition(!Preferences(storage).mcIntegration)
storage.set(true, forKey: "directKeys")
precondition(Preferences(storage).mcIntegration)
storage.set(false, forKey: "mcIntegration")
precondition(!Preferences(storage).mcIntegration)
storage.set(false, forKey: "tray")
storage.set(true, forKey: "mcIntegration")
let model = AppModel(storage: storage, engine: mock)
let controller = AppDelegate()
let display = NSScreen.screens[0]
let fieldCenter = CGPoint(x: display.visibleFrame.midX, y: display.visibleFrame.midY)
let top = display.frame.maxY
let anchor = CaretAnchor(
    rect: CGRect(x: fieldCenter.x, y: top - fieldCenter.y - 10, width: 0, height: 20),
    field: CGRect(x: fieldCenter.x - 40, y: top - fieldCenter.y - 20, width: 240, height: 40))
let queryLock = NSLock()
var allowed = false
var location: CaretAnchor? = anchor
var queries = 0
var nextGate: DispatchSemaphore?
var secure = false
let editorPID = getpid() + 1
var front: pid_t? = editorPID
let environment = SmartCaret.Environment(
    frontPID: { front }, secure: { secure },
    trusted: { queryLock.withLock { allowed } },
    locate: { _ in
        precondition(!Thread.isMainThread)
        let (result, gate) = queryLock.withLock {
            queries += 1
            let gate = nextGate
            nextGate = nil
            return (location, gate)
        }
        // Hold just one response to simulate an editor that answers after focus has changed.
        if let gate { precondition(gate.wait(timeout: .now() + 3) == .success) }
        return result
    })
func eventually(_ description: String, within seconds: Double = 0.6, _ condition: () -> Bool) {
    let end = ProcessInfo.processInfo.systemUptime + seconds
    while !condition() && ProcessInfo.processInfo.systemUptime < end { run(0.01) }
    precondition(condition(), description)
}
var queryCount: Int { queryLock.withLock { queries } }
controller.configure(model, testing: true, caretEnvironment: environment)
let hud = controller.hud!
run(0.15)
precondition(!hud.panel.canBecomeKey && !hud.panel.canBecomeMain)
precondition(hud.panel.collectionBehavior.contains(.canJoinAllSpaces))
precondition(hud.panel.collectionBehavior.contains(.fullScreenAuxiliary))
precondition(model.info.letter == "あ" && model.info.conversion == "繁")
let initial = hud.panel.frame
let menu = NSMenu()
controller.fill(menu)
precondition(menu.item(withTitle: "檢查更新…")?.isEnabled == true)
model.updateStatus = "下載中…"
controller.fill(menu)
precondition(menu.item(withTitle: "下載中…")?.isEnabled == false)
model.updateStatus = nil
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
precondition(model.settingsPage == 3)
for i in 0...3 {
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
model.setIntegration(true)
eventually("Re-enable McBopomofo before testing Fn 3 and 4") {
    model.keyAvailable(3) && model.keyAvailable(4)
}
let saved = Preferences(storage)
precondition(saved.sizeIndex == 2 && saved.locked && saved.theme == .paper)
precondition(
    Placement.clamp(
        .init(x: -800, y: 2000), size: .init(width: 104, height: 46),
        to: .init(x: 0, y: 0, width: 1920, height: 1080)) == .init(x: 4, y: 1030))
let keyIcon = KeyArt.trayIcon()
try! NSBitmapImageRep(data: keyIcon.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(
    to: output.appendingPathComponent("tray.png"))
// Use the test process's own AppKit editor to exercise the actual AX range API.
// This never requests trust, targets a different app or reads other windows.
func nativeGeometryTest() {
    let area = NSScreen.screens[0].visibleFrame
    let frame = CGRect(x: area.midX - 220, y: area.midY - 90, width: 440, height: 130)
    let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "あㄅA 輸入切換 游標測試"
    window.isReleasedWhenClosed = false
    let view = NSTextView(frame: CGRect(x: 20, y: 16, width: 400, height: 96))
    view.isEditable = true
    view.isSelectable = true
    view.font = NSFont.systemFont(ofSize: 17)
    view.setAccessibilityIdentifier("KanaBopoA.Test.Editor")
    window.contentView!.addSubview(view)
    window.makeFirstResponder(view)
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    run(0.10)
    func attr(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, key as CFString, &result) == .success ? result : nil
    }
    let own = AXUIElementCreateApplication(getpid())
    let windows = attr(own, kAXWindowsAttribute) as? [AXUIElement] ?? []
    let elements = windows.flatMap { (attr($0, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
    guard let editor = elements.first(where: { attr($0, kAXIdentifierAttribute) as? String == "KanaBopoA.Test.Editor" })
    else { fatalError("Missing native text fixture") }
    let originY = NSScreen.screens[0].frame.maxY
    for (contents, indices) in [("", [0]), ("測試文字", [0, 2, 4]), ("測試文字\n第二行字", [0, 2, 4, 5, 7, 9])] {
        view.string = contents
        window.displayIfNeeded()
        for index in indices {
            let range = NSRange(location: index, length: 0)
            view.setSelectedRange(range)
            let expected = view.firstRect(forCharacterRange: range, actualRange: nil)
            guard let ax = CaretReader.anchor(of: editor) else { fatalError("Missing caret, index \(index)") }
            let center = CGPoint(x: expected.minX, y: expected.midY)
            precondition(
                abs(ax.rect.minX - expected.minX) < 1 && abs(originY - ax.rect.maxY - expected.minY) < 1,
                "Native mismatch \(index), \(expected), \(ax.rect)")
            precondition(ax.origin(top: originY, screens: [area], click: center) != nil)
        }
    }
    print("PASS • native AX vs AppKit on blank, first, middle, end and multiline insertion points")
}
nativeGeometryTest()

let caret = controller.caret!
precondition(model.prefs.showHUD && model.prefs.smartCaret)
precondition(!CaretReader.allowed(role: kAXTextFieldRole, subrole: kAXSecureTextFieldSubrole, editable: true))
precondition(!CaretReader.allowed(role: kAXStaticTextRole, subrole: nil, editable: false))
precondition(CaretReader.allowed(role: kAXTextAreaRole, subrole: nil, editable: false))
precondition(BadgeInfo(nil, nil).caretGlyph == nil)
precondition(BadgeInfo(choices[2], nil).caretGlyph == "ㄅ")
precondition(BadgeInfo(choices[0], true).caretGlyph == "A")

let omnibox = CGRect(x: 207, y: 52, width: 1878, height: 24)
let urlAnchor = CaretReader.singleLineAnchor(omnibox, role: "AXTextField", subrole: nil, offset: 0)!
precondition(urlAnchor == CGRect(x: 207, y: 52, width: 0, height: 24))
precondition(
    CaretReader.singleLineAnchor(omnibox, role: "AXTextField", subrole: kAXSecureTextFieldSubrole, offset: 0)
        == nil)
precondition(CaretReader.singleLineAnchor(omnibox, role: "AXTextArea", subrole: nil, offset: 0) == nil)
precondition(CaretReader.singleLineAnchor(.zero, role: "AXTextField", subrole: nil, offset: 0) == nil)
print("PASS • Chrome blank omnibox geometry and password exclusions")

// Editable, non-secure controls can expose different subsets of AX geometry.
// These fixtures need neither a running browser nor access to the editor's text.
func checkCaretGeometry() {
    let field = CGRect(x: 1054, y: 1340, width: 713, height: 40)
    let line = CGRect(x: 1054, y: 1340, width: 713, height: 20)
    let invalid = CGRect(x: 0, y: 1440, width: 0, height: 0)
    let markedRun = CGRect(x: 1054, y: 1341, width: 73, height: 17)
    let insertion = CGRect(x: 1082, y: 1341, width: 0, height: 17)
    let marker = CGRect(x: 1089, y: 1341, width: 1, height: 17)
    let neighbor = CGRect(x: 1094, y: 1341, width: 7, height: 17)
    let middle = CaretGeometry(field: field, offset: 7, count: 11)
    let end = CaretGeometry(field: field, offset: 11, count: 11)
    let estimatedX = markedRun.minX + markedRun.width * 7 / 11

    func check(_ result: CGRect?, x: CGFloat, tolerance: CGFloat = 1, _ context: String) {
        guard let rect = result else { fatalError("No caret for " + context) }
        precondition(rect.height > 0 && rect.width <= 2 && abs(rect.minX - x) <= tolerance,
                     "\(context) expected x near \(x), got \(rect)")
        precondition(field.contains(CGPoint(x: rect.minX, y: rect.midY)), context)
    }

    check(middle.resolve(insertion: insertion, neighbor: neighbor, marker: marker, run: markedRun),
          x: insertion.minX, "Direct insertion")
    check(middle.resolve(insertion: invalid, neighbor: neighbor, marker: marker, run: markedRun),
          x: marker.minX, "Narrow marker beats a neighboring glyph")
    check(middle.resolve(insertion: invalid, neighbor: neighbor, marker: line, run: markedRun),
          x: neighbor.minX, "Neighbor beats a proportional estimate")
    check(end.resolve(neighbor: neighbor, marker: line, run: markedRun),
          x: neighbor.maxX, "Trailing edge of the last glyph")
    let blank = CaretGeometry(field: field, offset: 0, count: 1).resolve(insertion: invalid, marker: line)
    check(blank, x: line.minX, "Blank first line with a full-width marker")
    precondition(blank?.height == line.height, "A wide marker should retain the measured line height")

    check(CaretGeometry(field: field, offset: 0, count: 11).resolve(run: markedRun),
          x: markedRun.minX, "Start of run")
    check(middle.resolve(insertion: invalid, marker: line, run: markedRun),
          x: estimatedX, "Middle of run")
    check(end.resolve(insertion: invalid, marker: line, run: markedRun),
          x: markedRun.maxX, "End of run")
    let document = CaretGeometry(field: field, offset: 42, count: 68)
    check(document.resolve(marker: line, run: markedRun, localOffset: 7, localCount: 11),
          x: estimatedX, "Local range beats document range")
    check(document.resolve(marker: line, run: markedRun, localOffset: 11, localCount: 11),
          x: markedRun.maxX, "End of local run inside a larger document")

    check(CaretGeometry(field: field, offset: 0, count: 0).resolve(),
          x: field.minX, "Empty compact editor")
    check(end.resolve(singleLine: true), x: field.maxX - 1, tolerance: 4, "Single-line field fallback")
    check(end.resolve(), x: field.maxX - 1, tolerance: 4, "Compact multiline editor fallback")
    let tallField = CGRect(x: field.minX, y: field.minY, width: field.width, height: 140)
    let tallRun = CGRect(x: markedRun.minX, y: markedRun.minY, width: markedRun.width, height: 60)
    if let rect = CaretGeometry(field: tallField, offset: 7, count: 11).resolve(run: tallRun) {
        precondition(abs(rect.minX - estimatedX) > 1, "Do not interpolate across multiple lines")
    }
    let outside = marker.offsetBy(dx: field.width + 100, dy: 160)
    for result in [middle.resolve(insertion: outside), middle.resolve(marker: outside),
                   middle.resolve(neighbor: outside), middle.resolve(run: outside)] {
        if let rect = result {
            precondition(field.contains(CGPoint(x: rect.minX, y: rect.midY)), "Caret escaped the editor")
        }
    }
    let noFrame = CaretGeometry(field: nil, offset: nil, count: nil)
    precondition(noFrame.resolve() == nil)
    precondition(noFrame.resolve(insertion: invalid, neighbor: invalid, marker: invalid, run: invalid) == nil)
    print("PASS • direct, marker, neighbor, local run, field-edge and missing caret geometry")
}
checkCaretGeometry()

// Same locating logic for every app, input source and display arrangement.
var placements = 0
for frame in [
    CGRect(x: 0, y: 0, width: 1280, height: 800),
    CGRect(x: -2560, y: -420, width: 2560, height: 1440),
] {
    let work = CGRect(x: frame.minX, y: frame.minY + 80, width: frame.width, height: frame.height - 113)
    for h: CGFloat in [14, 24, 34, 56] {
        for w: CGFloat in [55, 160, 468, frame.width - 40] {
            for y: CGFloat in [frame.maxY - h - 1, frame.midY, frame.minY + 2] {
                for role in ["AXComboBox", "AXTextField", "AXSearchField"] {
                    for offset in [0, 2] {
                        let f = CGRect(x: frame.midX - w / 2, y: 800 - y - h, width: w, height: h)
                        let a = CaretReader.singleLineAnchor(f, role: role, subrole: nil, offset: offset)!
                        let anchor = CaretAnchor(rect: a, field: f)
                        let origin = anchor.origin(top: 800, screens: [frame], click: nil, visible: [work])!
                        let result = CGRect(origin: origin, size: CaretArt.size)
                        precondition(work.contains(result))
                        precondition(!result.contains(CGPoint(x: a.minX, y: y + h / 2)))
                        placements += 1
                    }
                }
            }
        }
    }
}
print("PASS • \(placements) placements across full-screen, normal, and secondary displays")
let leftDisplay = CGRect(x: -1600, y: -240, width: 1600, height: 900)
let lowDisplay = CGRect(x: 1800, y: -1200, width: 1200, height: 900)
for frame in [leftDisplay, lowDisplay] {
    for x in [frame.minX + 1, frame.maxX - 2] {
        for y in [frame.minY + 10, frame.maxY - 10] {
            let b = CaretAnchor(rect: CGRect(x: x, y: 1000 - y - 8, width: 0, height: 16), field: nil)
            let point = b.origin(top: 1000, screens: [leftDisplay, lowDisplay], click: nil)!
            let label = CGRect(origin: point, size: CaretArt.size)
            precondition(frame.contains(label) && !label.contains(CGPoint(x: x, y: y)))
        }
    }
}
precondition(CaretAnchor(rect: .zero, field: nil).origin(top: 1000, screens: [leftDisplay], click: nil) == nil)
precondition(anchor.origin(top: top, screens: [display.visibleFrame], click: fieldCenter) != nil)

caret.start(listen: false)
run(0.08)
caret.trigger()
run(0.1)
precondition(!model.caretTrusted && caret.panel == nil && queryLock.withLock { queries == 0 })
queryLock.withLock { allowed = true }
caret.refreshAccess()
eventually("Grant access") { model.caretTrusted }
let trustedWindow = SettingsWindow(model, page: 3)
trustedWindow.window!.setFrameOrigin(NSPoint(x: -5500, y: -5500))
trustedWindow.window!.appearance = NSAppearance(named: .darkAqua)
trustedWindow.window!.orderFrontRegardless()
run(0.30)
capture("settings-granted", trustedWindow.window!.contentView!)
trustedWindow.close()
let keptFrame = hud.panel.frame
for (show, smart) in [(false, false), (true, false), (false, true), (true, true)] {
    model.prefs.showHUD = show
    model.prefs.smartCaret = smart
    run(0.06)
    let savedState = Preferences(storage)
    precondition(savedState.showHUD == show && savedState.smartCaret == smart)
    precondition(hud.panel.isVisible == show && (controller.tray != nil) == !show)
    controller.fill(menu)
    precondition(menu.item(withTitle: "右上角浮窗")?.state == (show ? .on : .off))
    precondition(menu.item(withTitle: "文字游標提示")?.state == (smart ? .on : .off))
    let beforeQuery = queryCount
    caret.trigger()
    run(0.15)
    precondition((caret.panel?.isVisible == true) == smart)
    precondition((queryCount > beforeQuery) == smart)
}
precondition(hud.panel.frame == keptFrame)
let panel = caret.panel!
precondition(!panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents)
// Short editors can have controls directly below the insertion point. Keep
// the panel above the text unless the top edge leaves too little room.
precondition(panel.frame.minY > fieldCenter.y + 10 && panel.frame.minX >= fieldCenter.x + 8)
let edgeScreen = CGRect(x: 0, y: 0, width: 1000, height: 700)
let topLine = CaretAnchor(rect: CGRect(x: 100, y: 6, width: 0, height: 20),
                          field: CGRect(x: 96, y: 2, width: 240, height: 38))
let below = topLine.origin(top: edgeScreen.maxY, screens: [edgeScreen], click: nil)!
precondition(below.y + CaretArt.size.height < edgeScreen.maxY - 26 && below.x >= 120)
let multiline = CaretAnchor(rect: anchor.rect, field: anchor.field!.insetBy(dx: 0, dy: -120))
let middle = multiline.origin(top: top, screens: [display.visibleFrame], click: nil)!
precondition(middle.y > fieldCenter.y + 10 && middle.x > fieldCenter.x)

for (number, glyph) in [(1, "A"), (2, "あ"), (3, "繁"), (4, "简"), (4, "简")] {
    model.performDirect(number)
    run(0.14)
    precondition(caret.displayedGlyph == glyph && panel.isVisible && hud.panel.isVisible)
    capture("caret-\(number)", panel.contentView!)
}
let beforeBurst = queryCount
for n in [1, 3, 4, 2, 3, 4] { model.performDirect(n) }
run(0.22)
precondition(caret.displayedGlyph == "简" && panel.isVisible && queryCount == beforeBurst + 1)
print("PASS • independent HUD and caret toggles, Fn 1–4, repeated keys and rapid switching")

// Check the entire interval, including the previous three-second dismissal deadline.
let deadline = ProcessInfo.processInfo.systemUptime + 4.15
repeat {
    run(0.04)
    precondition(panel.isVisible && caret.displayedGlyph == "简", "Stationary caret timed out")
} while ProcessInfo.processInfo.systemUptime < deadline

func shiftCaret(_ dx: CGFloat) {
    queryLock.withLock { location = CaretAnchor(rect: anchor.rect.offsetBy(dx: dx, dy: 0), field: anchor.field) }
}
let originalX = panel.frame.minX
shiftCaret(64)
caret.editorChanged(selection: true)
eventually("Selection must follow the insertion point without a typing pause", within: 0.3) {
    precondition(panel.isVisible && caret.displayedGlyph == "简", "Selection hid the badge")
    return abs(panel.frame.minX - originalX - 64) <= 1
}
// The click path must query the current editor even if the input source has not changed.
shiftCaret(120)
let beforeClick = queryCount
caret.trigger()
eventually("Click did not re-query the caret") {
    queryCount > beforeClick && panel.isVisible && abs(panel.frame.minX - originalX - 120) <= 1
}
// Editors do not always send selection notifications when their windows move.
shiftCaret(36)
eventually("Periodic check did not follow the silent editor move", within: 1.6) {
    precondition(panel.isVisible && caret.displayedGlyph == "简")
    return abs(panel.frame.minX - originalX - 36) <= 1
}
print("PASS • 4+ seconds uninterrupted visibility, selection movement, click and idle re-query")

let beforeFocus = queryCount
queryLock.withLock { location = nil }
caret.editorChanged(selection: false)
precondition(!panel.isVisible && caret.displayedGlyph == nil)
eventually("First lookup after focus change") { queryCount > beforeFocus }
run(0.065)
precondition(!panel.isVisible)
shiftCaret(0)
eventually("Retry when the newly focused editor becomes available", within: 0.75) {
    queryCount >= beforeFocus + 2 && panel.isVisible && abs(panel.frame.minX - originalX) <= 1
}
front = nil
eventually("Lost focus without an AX notification") { !panel.isVisible && caret.displayedGlyph == nil }
front = editorPID
let beforeSecure = queryCount
secure = true
caret.trigger()
run(0.15)
precondition(!panel.isVisible && queryCount == beforeSecure)
secure = false

func delayedResponse(_ description: String, change: () -> Void) {
    let gate = DispatchSemaphore(value: 0)
    queryLock.withLock { nextGate = gate }
    caret.trigger()
    eventually("Waiting for pending AX lookup: \(description)") { queryLock.withLock { nextGate == nil } }
    change()
    gate.signal()
    run(0.19)
    precondition(!panel.isVisible && caret.displayedGlyph == nil, description)
}
delayedResponse("Old editor replied after app switch") { front = editorPID + 1 }
delayedResponse("Secure input began during lookup") { secure = true }
secure = false
delayedResponse("Lookup replied while disabled") { model.prefs.smartCaret = false }
precondition(hud.panel.isVisible && !Preferences(storage).smartCaret)
model.prefs.smartCaret = true
run(0.1)
caret.trigger()
eventually("Re-enabling caret should allow new lookups") { panel.isVisible }
queryLock.withLock { allowed = false }
caret.refreshAccess()
eventually("Revoked accessibility trust should hide the label") { !model.caretTrusted && !panel.isVisible }
let afterRevoke = queryCount
caret.trigger()
run(0.15)
precondition(queryCount == afterRevoke && caret.displayedGlyph == nil)
caret.stop()
print("PASS • focus retry, missing focus, secure entry, stale replies, disabling and access revocation")
model.stop()
hud.panel.orderOut(nil)
print(
    "PASS • app menu, source and conversion clicks, persistent badge dimensions, あ → ㄅ → A → あ, settings & bounds"
)
