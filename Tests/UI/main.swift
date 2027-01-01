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
func bitmap(_ view: NSView) -> NSBitmapImageRep {
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let r = view.bounds
    guard let rep = view.bitmapImageRepForCachingDisplay(in: r) else { fatalError("no image") }
    view.cacheDisplay(in: r, to: rep)
    return rep
}
func capture(_ name: String, _ view: NSView) {
    let data = bitmap(view).representation(using: .png, properties: [:])!
    try! data.write(to: output.appendingPathComponent(name + ".png"))
}
var choices = [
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
var conversionWriteCount = 0
let mock = InputEngine(
    backend: .init(
        enabledSources: { choices }, currentID: { active },
        select: {
            active = $0
            return true
        }, readSimplified: { mode },
        setSimplified: { value in
            conversionWriteCount += 1
            conversionRequests.append(value)
            mode = value
            return true
        }, integrated: .init(read: { mode }, write: { value in
            conversionWriteCount += 1
            mode = value
            return true
        })))
let domain = "local.KanaBopoA.Tests." + UUID().uuidString
let storage = UserDefaults(suiteName: domain)!
defer { storage.removePersistentDomain(forName: domain) }
precondition(!Preferences(storage).mcIntegration)
storage.set(true, forKey: "directKeys")
precondition(Preferences(storage).mcIntegration)
storage.set(false, forKey: "mcIntegration")
precondition(!Preferences(storage).mcIntegration)
storage.set(true, forKey: "mcIntegration")
let model = AppModel(storage: storage, engine: mock)
model.includesInput = true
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
var awaitingGeometry = false
var editorWindows: [InputHintWindow] = []
var queries = 0
var nextGate: DispatchSemaphore?
var secure = false
var securePosition: CaretReading = .protected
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
        return result.map(CaretReading.located) ?? (queryLock.withLock { awaitingGeometry } ? .unavailable : .excluded)
    }, secureLocate: { _ in
        queryLock.withLock { securePosition }
    }, windows: { _ in
        precondition(!secure)
        return queryLock.withLock { editorWindows }
    })
func eventually(_ description: String, within seconds: Double = 0.6, _ condition: () -> Bool) {
    let end = ProcessInfo.processInfo.systemUptime + seconds
    while !condition() && ProcessInfo.processInfo.systemUptime < end { run(0.01) }
    precondition(condition(), description)
}
var queryCount: Int { queryLock.withLock { queries } }
controller.configure(model, testing: true, caretEnvironment: environment)
let hud = controller.hud!
// Never change the user's physical keyboard state from the UI tests.
var capsClicks = 0
hud.badge.onToggleCapsLock = {
    capsClicks += 1
    model.setCapsLock(!model.info.capsLock)
}
run(0.15)
precondition(!hud.panel.canBecomeKey && !hud.panel.canBecomeMain)
precondition(hud.panel.collectionBehavior.contains(.canJoinAllSpaces))
precondition(hud.panel.collectionBehavior.contains(.fullScreenAuxiliary))
precondition(model.info.letter == "あ" && model.info.conversion == "繁")
let initial = hud.panel.frame
let menu = NSMenu()
controller.fill(menu)
precondition(menu.item(withTitle: "檢查更新…")?.isEnabled == true)
model.isUpToDate = true
controller.fill(menu)
precondition(menu.item(withTitle: "當下最新")?.isEnabled == true)
precondition(menu.item(withTitle: "當下最新")?.image != nil)
model.isUpToDate = false
model.availableUpdateVersion = "4.0.2"
controller.fill(menu)
precondition(menu.item(withTitle: "更新至 4.0.2…")?.image != nil)
precondition(menu.item(withTitle: "更新至 4.0.2…")?.action == #selector(AppDelegate.checkForUpdates))
model.availableUpdateVersion = nil
print("PASS • manual, latest and available updates have distinct clickable menu rows")
model.updateStatus = "下載中…"
controller.fill(menu)
precondition(menu.item(withTitle: "下載中…")?.isEnabled == false)
model.updateStatus = nil
controller.fill(menu)
precondition(menu.items.compactMap { $0.representedObject as? String }.count >= 3)
let integrated = InputChoice(id: InputChoice.integratedDomain + ".KanaBopoA.Bopomofo",
                             name: "小古注音", symbol: "注", bundleID: InputChoice.integratedDomain)
choices.append(integrated)
controller.fill(menu)
precondition(menu.items.compactMap { $0.representedObject as? String }.count == 3)
precondition(menu.items.filter { $0.title.contains("小麥注音") }.isEmpty)
for title in ["輸出簡體中文", "使用半形標點符號", "聯想詞", "小古注音設定…", "關於小古注音…"] {
    precondition(menu.item(withTitle: title) != nil, title)
}
precondition(menu.items.filter { $0.title.contains("設定") }.map(\.title) == ["小古注音設定…"])
precondition(menu.item(withTitle: "小古注音設定…")?.action == #selector(AppDelegate.openPreferences))
precondition(menu.item(withTitle: "使用者詞彙")?.submenu?.items.count == 3)
print("PASS • unified menu, one source, options, phrase commands, settings")
let initialHUD = model.prefs.showHUD
let commandName = AppDelegate.switcherCommand
controller.fromSystemMenu(Notification(name: commandName, object: "hud", userInfo: ["notAllowed": true]))
controller.fromSystemMenu(Notification(name: commandName, object: "invalid"))
precondition(model.prefs.showHUD == initialHUD)
controller.fromSystemMenu(Notification(name: commandName, object: "hud"))
precondition(model.prefs.showHUD != initialHUD)
controller.fromSystemMenu(Notification(name: commandName, object: "hud"))
precondition(model.prefs.showHUD == initialHUD)
choices.removeLast()
controller.fill(menu)
// A pointer event may carry a snapshot of Caps Lock from before the click.
// Exercise both redraw paths without changing the system modifier state.
func moveAway(from view: NSView) {
    let window = view.window!
    let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    let moved = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: .capsLock,
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 2, clickCount: 0, pressure: 0)!
    view.mouseMoved(with: moved)
    let exited = NSEvent.enterExitEvent(with: .mouseExited, location: CGPoint(x: -2, y: -2), modifierFlags: .capsLock,
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 3, trackingNumber: 0, userData: nil)!
    view.mouseExited(with: exited)
    run(0.2)
}
let glyphPoint = CGPoint(x: CaretArt.body.midX, y: CaretArt.body.midY)
func clickCaret(_ panel: CaretPanel, at local: CGPoint, dragTo end: CGPoint? = nil, settle: Double = 0.09) {
    let view = panel.contentView!
    let start = view.convert(local, to: nil)
    eventually("Window server did not present the caret button at \(start) in \(panel.frame)") {
        panel.isVisible && NSWindow.windowNumber(at: panel.convertPoint(toScreen: start),
                                                belowWindowWithWindowNumber: 0) == panel.windowNumber
    }
    let key = NSApp.keyWindow, main = NSApp.mainWindow
    var events: [NSEvent.EventType] = [.leftMouseDown]
    if end != nil { events.append(.leftMouseDragged) }
    events.append(.leftMouseUp)
    for kind in events {
        let point = kind == .leftMouseDown ? start : view.convert(end ?? local, to: nil)
        let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1)!
        app.postEvent(event, atStart: false)
    }
    run(settle)
    precondition(NSApp.keyWindow === key && NSApp.mainWindow === main)
}
func click(_ x: CGFloat, y: CGFloat = 23, release: CGPoint? = nil, flags: NSEvent.ModifierFlags = []) {
    // Dispatch through AppKit so window targeting and hit testing are exercised too.
    let body = hud.badge.bodyRect
    let panel = hud.panel
    precondition(!panel.ignoresMouseEvents && panel.isVisible)
    let start = CGPoint(x: x, y: y)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let art = type == .leftMouseDown ? start : (release ?? start)
        let local = NSPoint(x: body.minX + body.width * art.x / 104, y: body.minY + body.height * art.y / 46)
        precondition(hud.badge.bounds.contains(local))
        precondition(hud.badge.hitTest(hud.badge.convert(local, to: hud.badge.superview)) === hud.badge)
        let point = hud.badge.convert(local, to: nil)
        let e = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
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
precondition(model.settingsPage == .general)
let isolatedPreferences = MainActor.assumeIsolated { TypingPreferences(domain: domain) }
do {
    let w = SettingsWindow(model, typing: isolatedPreferences)
    let panel = w.window!
    panel.setFrameOrigin(NSPoint(x: -5700, y: -5700))
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.orderFrontRegardless()
    run(0.32)
    capture("settings-enable", panel.contentView!)
    let previous = active
    choices.append(integrated)
    active = integrated.id
    mock.refresh()
    run(0.25)
    precondition(model.onboard && model.includesInput)
    model.availableUpdateVersion = "4.0.2"
    run(0.2)
    capture("settings-update", panel.contentView!)
    model.availableUpdateVersion = nil
    model.isUpToDate = true
    let frame = panel.frame
    func settingsClick(_ x: CGFloat, _ y: CGFloat) {
        let point = NSPoint(x: x, y: panel.contentView!.bounds.height - y)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            panel.sendEvent(event)
        }
        run(0.17)
    }
    for (i, page) in SettingsPage.allCases.enumerated() {
        settingsClick(85, CGFloat(103 + i * 40))
        precondition(model.settingsPage == page, "Sidebar failed at " + page.rawValue)
        precondition(frame == panel.frame && w.window === panel)
        capture("settings-\(i)", panel.contentView!)
        if page == .typing {
            func toggleTest(_ y: CGFloat, _ value: @MainActor (TypingPreferences) -> Bool) {
                let initial = MainActor.assumeIsolated { value(isolatedPreferences) }
                settingsClick(696, y)
                precondition(MainActor.assumeIsolated { value(isolatedPreferences) } != initial)
                settingsClick(696, y)
                precondition(MainActor.assumeIsolated { value(isolatedPreferences) } == initial)
            }
            toggleTest(92) { $0.onDeviceAdvice }
            toggleTest(151) { $0.highlightTypos }
            precondition(MainActor.assumeIsolated { isolatedPreferences.highlightTypos })
            settingsClick(696, 502)
            precondition(storage.object(forKey: "ChooseCandidateUsingSpaceKey") as? Bool == false)
            settingsClick(696, 502)
            precondition(storage.object(forKey: "ChooseCandidateUsingSpaceKey") as? Bool == true)
        }
        if page == .display {
            settingsClick(696, 207)
            precondition(!model.prefs.showHUD)
            settingsClick(696, 207)
            precondition(model.prefs.showHUD)
        }
    }
    model.settingsPage = .general
    panel.appearance = NSAppearance(named: .aqua)
    run(0.27)
    capture("settings-light", panel.contentView!)
    w.close()
    active = previous
    choices.removeLast()
    mock.refresh()
    print("PASS • one settings entry and six working sidebar buttons in one stable window")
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
precondition(abs(hud.badge.bodyRect.width - 129) < 0.5)
model.prefs.opacity = 0.65
precondition(abs(hud.panel.alphaValue - 0.65) < 0.01)
model.prefs.locked = true
let prior = model.info.simplified
func checkHUDSwitch() {
    let frame = hud.panel.frame, source = active, requests = conversionRequests
    let original = model.info.capsLock, before = capsClicks
    let menu = hud.badge.onMenu
    var menus = 0
    hud.badge.onMenu = { _ in menus += 1 }
    defer { hud.badge.onMenu = menu }
    let body = hud.badge.bodyRect
    let top = hud.panel.convertPoint(toScreen: CGPoint(x: body.minX + body.width * 6 / 104,
                                                       y: body.minY + body.height * 50 / 46))
    eventually("Unlit HUD switch must be hittable above the key") {
        NSWindow.windowNumber(at: top, belowWindowWithWindowNumber: 0) == hud.panel.windowNumber
    }
    click(6, y: 44) // Center overlaps the source key.
    precondition(capsClicks == before + 1 && model.info.capsLock != original)
    click(6, y: 50) // Upper part extends beyond the button.
    precondition(capsClicks == before + 2 && model.info.capsLock == original)
    moveAway(from: hud.badge)
    precondition(!model.info.capsLock && capsClicks == before + 2)
    checkDot(hud.badge, canvas: KeyArt.canvas, center: CGPoint(x: 10, y: 10), diameter: 18,
             enabled: false, label: "HUD after exit")
    click(-2, y: 51) // Transparent corner inside the bounding square.
    click(6, y: 44, release: CGPoint(x: 25, y: 23))
    click(25, release: CGPoint(x: 6, y: 44))
    precondition(menus == 0)
    click(6, y: 44, flags: .control)
    precondition(menus == 1 && capsClicks == before + 2 && model.info.capsLock == original)
    precondition(active == source && requests == conversionRequests)
    precondition(hud.panel.frame == frame && !hud.panel.isKeyWindow)
}
for size in [0, 1, 2] {
    model.prefs.sizeIndex = size
    checkHUDSwitch()
    click(79)
    precondition(model.info.letter == "ㄅ" && model.info.simplified != prior)
    click(79)
    precondition(model.info.simplified == prior)
}
print("PASS • Caps Lock HUD switch at all sizes, overhang, cancellation and Control-click")
let beforeDisable = conversionRequests
model.setIntegration(false)
run(0.1)
precondition(!model.keyAvailable(3) && !model.keyAvailable(4))
precondition(model.info.simplified == nil && model.keyAvailable(1) && model.keyAvailable(2))
var setup = false
model.onIntegrationSettings = { setup = true }
click(79)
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
// Use the test process's own AppKit editor to exercise the actual AX range API.
// This never requests trust, targets a different app or reads other windows.
func nativeGeometryTest() {
    let area = NSScreen.screens[0].visibleFrame
    let frame = CGRect(x: area.midX - 220, y: area.midY - 90, width: 440, height: 130)
    let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "小古注音 游標測試"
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
            guard case let .located(ax) = CaretReader.read(element: editor) else { fatalError("Missing caret, index \(index)") }
            precondition(
                abs(ax.rect.minX - expected.minX) < 1 && abs(originY - ax.rect.maxY - expected.minY) < 1,
                "Native mismatch \(index), \(expected), \(ax.rect)")
            precondition(ax.origin(top: originY, screens: [area]) != nil)
        }
    }
    print("PASS • native AX vs AppKit on blank, first, middle, end and multiline insertion points")

    // Drive the real panel from the fixture's own AX element. Only the identity
    // and input source are simulated, so this needs no cross-app permissions.
    let previous = active
    let previousMode = mode
    let previousTrust = model.caretTrusted
    let previousPrefs = model.prefs
    let previousChoices = choices
    let tracker = SmartCaret(model, environment: .init(
        frontPID: { editorPID }, secure: { false }, trusted: { true },
        locate: { _ in CaretReader.read(element: editor) },
        windows: { _ in fatalError("A native text view should not need a window estimate") }))
    let english = choices[0], japanese = choices[1]
    // Use a different source order from Fn 1–3. The caret always cycles,
    // even when the HUD opens a menu and the Fn shortcuts are disabled.
    let initialWrites = conversionWriteCount
    choices = [integrated, japanese, english]
    active = english.id
    mode = true
    mock.refresh()
    model.prefs.clickSwitch = false
    model.prefs.directKeys = false
    defer {
        tracker.stop()
        choices = previousChoices
        model.prefs = previousPrefs
        active = previous
        mode = previousMode
        mock.refresh()
        model.caretTrusted = previousTrust
    }
    view.string = "小古注音    abcdefghijklmn"
    window.displayIfNeeded()
    tracker.start(listen: false)
    eventually("Fixture is ready") { model.caretTrusted }
    let reordered = [(english, "A", "简"), (integrated, "简", "あ"), (japanese, "あ", "A")]
    for (input, glyph, next) in reordered {
        precondition(active == input.id)
        tracker.inputChanged()
        if input.isIntegrated {
            tracker.nativePosition(nil, owner: editorPID)
        }
        for index in [0, 9, 16] {
            let range = NSRange(location: index, length: 0)
            view.setSelectedRange(range)
            let expected = view.firstRect(forCharacterRange: range, actualRange: nil)
            tracker.editorChanged(selection: true)
            eventually("Panel should follow insertion point at index \(index)") {
                guard let panel = tracker.panel, panel.isVisible, tracker.displayedGlyph == glyph
                else { return false }
                guard area.contains(panel.frame) else { return false }
                let box = CaretArt.body.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
                let above = abs(box.minY - expected.maxY - 5) < 1
                let below = abs(expected.minY - box.maxY - 5) < 1
                return (above || below) && abs(box.minX - expected.minX - (above ? 8 : 24)) < 1
            }
        }
        let badge = tracker.panel!
        badge.onToggleCapsLock = { fatalError("Glyph activated the Caps Lock switch") }
        let text = view.string, selection = view.selectedRange()
        clickCaret(badge, at: glyphPoint)
        eventually("Caret click \(glyph) → \(next)") { model.info.caretGlyph == next }
        precondition(window.firstResponder === view && view.string == text && view.selectedRange() == selection)
        precondition(mode == true && conversionWriteCount == initialWrites)
    }
    model.prefs.clickSwitch = true
    for (input, _, next) in reordered {
        precondition(active == input.id)
        click(23)
        eventually("HUD and caret follow the same system order") { model.info.caretGlyph == next }
    }
    precondition(active == english.id && mode == true && conversionWriteCount == initialWrites)
    tracker.inputChanged()
    eventually("Caret wraps to English") { tracker.displayedGlyph == "A" && tracker.panel?.isVisible == true }
    choices = [integrated, english]
    mock.refresh()
    clickCaret(tracker.panel!, at: glyphPoint)
    eventually("No Japanese source, keep simplified Chinese") {
        active == integrated.id && model.info.caretGlyph == "简"
    }
    click(23)
    precondition(active == english.id && mode == true && conversionWriteCount == initialWrites)
    print("PASS • live AppKit panel at 9 AX insertion points across English, Japanese and Chinese fallback")
    print("PASS • HUD and caret follow A → 简 → あ → A, missing Japanese skipped, editor focus retained")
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

precondition(BadgeInfo(integrated, true).caretGlyph == "简")
precondition(BadgeInfo(integrated, false).caretGlyph == "繁")
let omnibox = CGRect(x: 207, y: 52, width: 1878, height: 24)
let urlAnchor = CaretGeometry(field: omnibox, offset: 0, count: 0).resolve(singleLine: true)
precondition(urlAnchor == CGRect(x: 207, y: 52, width: 0, height: 24))
precondition(CaretGeometry(field: .zero, offset: 0, count: 0).resolve(singleLine: true) == nil)
print("PASS • blank omnibox geometry and password metric isolation")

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
    let frameOnly = CaretGeometry(field: field, offset: nil, count: nil)
    check(frameOnly.resolve(marker: marker), x: marker.minX, "Direct marker without a numeric range")
    check(frameOnly.resolve(), x: field.minX, "Compact accessible field with no range")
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

// Window metadata has already been restricted to the active process.
func checkInputHintGeometry() {
    func window(_ id: UInt32, _ rect: CGRect, level: Int = 3) -> InputHintWindow {
        InputHintWindow(id: id, rect: rect, level: level)
    }
    func expect(_ windows: [InputHintWindow], previous: Set<UInt32>, x: CGFloat, y: CGFloat) {
        guard let point = InputHint.locate(windows, previous: previous) else {
            fatalError("Missing input hint near (\(x), \(y))")
        }
        precondition(abs(point.x - x) < 0.01 && abs(point.y - y) < 0.01, "Unexpected hint at \(point)")
    }

    let frame = CGRect(x: 121, y: 497, width: 1269, height: 850)
    let box = CGRect(x: 177, y: 510, width: 84, height: 77)
    let surface = window(1, frame, level: 0)
    let hint = window(2, box)
    let other = window(3, box.offsetBy(dx: 170, dy: 40))
    expect([hint, surface], previous: [1], x: 219, y: 522.32)
    expect([surface, other, hint], previous: [1, 3], x: 219, y: 522.32)
    // The lower edge extends one point beyond the surface, but the center is inside.
    let full = window(4, CGRect(x: 0, y: 0, width: 2560, height: 1440), level: 3)
    let bottom = window(5, CGRect(x: 882, y: 1364, width: 84, height: 77))
    expect([full, bottom], previous: [4], x: 924, y: 1376.32)
    for scale: CGFloat in [0.75, 1.25, 1.5] {
        let scaled = CGRect(x: 177, y: 510, width: 84 * scale, height: 77 * scale)
        expect([surface, window(2, scaled)], previous: [1], x: 177 + 42 * scale, y: 510 + 12.32 * scale)
    }
    // Inclusive size and aspect-ratio limits, then just outside each limit.
    for (w, h) in [(54, 50), (148, 126), (64, 80), (112, 80)] {
        let edge = CGRect(x: 177, y: 510, width: w, height: h)
        expect([surface, window(2, edge)], previous: [1], x: edge.midX, y: 510 + CGFloat(h) * 0.16)
    }
    for (w, h) in [(53, 60), (149, 120), (60, 49), (104, 127), (63, 80), (113, 80)] {
        let invalid = CGRect(x: 177, y: 510, width: w, height: h)
        precondition(InputHint.locate([surface, window(2, invalid)], previous: [1]) == nil)
    }
    precondition(InputHint.locate([surface, hint], previous: [1, 2]) == nil)
    for windows in [
        [surface, hint, other], [surface], [hint],
        [surface, window(2, box, level: 0)], [surface, window(2, box, level: 4)],
        [window(1, frame, level: 2), hint],
        [surface, window(2, CGRect(x: frame.maxX - 41, y: box.minY, width: 84, height: 77))],
    ] {
        precondition(InputHint.locate(windows, previous: [1]) == nil, "Ambiguous or ineligible input hint")
    }
    var state = InputHintState()
    let first = CGPoint(x: 210, y: 520)
    state.focus(123)
    state.clicked(first)
    precondition(state.resolve([surface])?.rect.midY == first.y)
    state.switched()
    precondition(state.resolve([surface, hint])?.rect.minX == 219)
    precondition(state.resolve([surface])?.rect.minX == 219)
    precondition(state.resolve([window(1, frame.offsetBy(dx: 2, dy: 5), level: 0)]) == nil)
    state.clicked(first)
    precondition(state.resolve([surface, hint]) != nil)
    state.switched()
    precondition(state.resolve([surface, hint])?.rect.minX == first.x)
    state.clicked(nil)
    precondition(state.resolve([surface, other]) == nil)
    state.clicked(first)
    state.focus(321)
    precondition(state.resolve([surface]) == nil)
    state.clicked(first)
    precondition(state.resolve([other]) == nil)
    state.measured(in: 321)
    state.focus(321)
    state.switched()
    precondition(!state.watching && state.resolve([surface, hint]) == nil)
    state.focus(123)
    state.switched()
    precondition(state.resolve([surface, hint]) != nil)
    state.measured(in: 123)
    state.clicked(first)
    precondition(state.resolve([surface])?.rect.midY == first.y)
    precondition(InputHint.textPointer(.iBeam) && !InputHint.textPointer(.arrow))
    print("PASS • input hint position, scaling, geometry limits, visibility, window levels and stale IDs")
}
checkInputHintGeometry()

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
                        precondition(CaretReader.allowed(role: role, subrole: nil, editable: false))
                        let a = CGRect(x: f.minX + CGFloat(offset), y: f.minY, width: 0, height: h)
                        let anchor = CaretAnchor(rect: a, field: f)
                        let origin = anchor.origin(top: 800, screens: [frame], visible: [work])!
                        // IMK has the insertion rectangle but no editor frame.
                        let insertion = CGRect(x: a.minX, y: y, width: 0, height: h)
                        precondition(origin == CaretPlacement.origin(for: insertion, in: work),
                                     "Changing providers moved the hit target")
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
            let point = b.origin(top: 1000, screens: [leftDisplay, lowDisplay])!
            let label = CGRect(origin: point, size: CaretArt.size)
            precondition(frame.contains(label) && !label.contains(CGPoint(x: x, y: y)))
        }
    }
}
precondition(CaretAnchor(rect: .zero, field: nil).origin(top: 1000, screens: [leftDisplay]) == nil)
precondition(anchor.origin(top: top, screens: [display.visibleFrame]) != nil)

caret.start(listen: false)
run(0.08)
caret.trigger()
run(0.1)
precondition(!model.caretTrusted && caret.panel == nil && queryLock.withLock { queries == 0 })
queryLock.withLock { allowed = true }
caret.refreshAccess()
eventually("Grant access") { model.caretTrusted }
model.settingsPage = .display
let trustedWindow = SettingsWindow(model, typing: isolatedPreferences)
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
    precondition(hud.panel.isVisible == show)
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
precondition(!panel.canBecomeKey && !panel.canBecomeMain && !panel.ignoresMouseEvents)
// Short editors can have controls directly below the insertion point. Keep
// the panel above the text unless the top edge leaves too little room.
precondition(KeyArt.canvas == CGSize(width: 108, height: 54))
precondition(CaretArt.size == CGSize(width: 36, height: 35))
precondition(CaretArt.body == CGRect(x: 2, y: 0, width: 34, height: 30))
let aboveBody = CaretArt.body.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
precondition(display.visibleFrame.contains(panel.frame) && panel.frame.contains(aboveBody))
precondition(abs(aboveBody.minY - fieldCenter.y - 10 - 5) < 1 && abs(aboveBody.minX - fieldCenter.x - 8) < 1)
// The first line of a large editor used to flip the panel from below
// to above the insertion point whenever the input source changed.
let tallField = CGRect(x: anchor.rect.minX - 4, y: anchor.rect.minY, width: 500, height: 380)
let firstLine = CaretAnchor(rect: anchor.rect, field: tallField)
precondition(firstLine.origin(top: top, screens: [display.visibleFrame]) ==
             CaretAnchor(rect: anchor.rect, field: nil).origin(top: top, screens: [display.visibleFrame]))
let edgeScreen = CGRect(x: 0, y: 0, width: 1000, height: 700)
let topLine = CaretAnchor(rect: CGRect(x: 100, y: 6, width: 0, height: 20),
                          field: CGRect(x: 96, y: 2, width: 240, height: 38))
let below = topLine.origin(top: edgeScreen.maxY, screens: [edgeScreen])!
let belowBody = CaretArt.body.offsetBy(dx: below.x, dy: below.y)
precondition(edgeScreen.contains(CGRect(origin: below, size: CaretArt.size)))
precondition(abs(edgeScreen.maxY - 26 - belowBody.maxY - 5) < 1 && abs(belowBody.minX - 100 - 24) < 1)
let multiline = CaretAnchor(rect: anchor.rect, field: anchor.field!.insetBy(dx: 0, dy: -120))
let middle = multiline.origin(top: top, screens: [display.visibleFrame])!
let middleBody = CaretArt.body.offsetBy(dx: middle.x, dy: middle.y)
precondition(display.visibleFrame.contains(CGRect(origin: middle, size: CaretArt.size)))
precondition(abs(middleBody.minY - fieldCenter.y - 10 - 5) < 1 && abs(middleBody.minX - fieldCenter.x - 8) < 1)

// Measure the displayed views, so a stale NSImage with the same glyph cannot pass.
// Bitmap rows count from the top. Convert each pixel back to the original art's
// points to cover both Retina scales and the user's resized HUD.
func checkDot(_ view: NSView, canvas: CGSize, center: CGPoint, diameter: CGFloat, enabled: Bool, label: String) {
    let image = bitmap(view)
    let sx = CGFloat(image.pixelsWide) / canvas.width
    let sy = CGFloat(image.pixelsHigh) / canvas.height
    var count: CGFloat = 0
    var sum = CGPoint.zero
    let radius = diameter / 2
    let expected = CGRect(x: center.x - radius, y: center.y - radius, width: diameter, height: diameter)
    precondition(CGRect(origin: .zero, size: canvas).contains(expected))
    var painted = CGRect.null
    for y in 0..<Int(ceil((expected.maxY + 3) * sy)) {
        for x in 0..<Int(ceil((expected.maxX + 3) * sx)) {
            guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                c.alphaComponent > 0.85, c.redComponent < 0.09, c.blueComponent < 0.09,
                abs(c.greenComponent - 240.0 / 255) < 0.035 else { continue }
            count += 1
            sum.x += (CGFloat(x) + 0.5) / sx
            sum.y += (CGFloat(y) + 0.5) / sy
            painted = painted.union(CGRect(x: CGFloat(x) / sx, y: CGFloat(y) / sy, width: 1 / sx, height: 1 / sy))
        }
    }
    if enabled {
        // Check every edge, including the top and left where the dot extends past the body.
        // Allow a fringe of partially covered pixels around the circle.
        let area = CGFloat.pi * radius * radius
        let edgeTolerance = max(1, 1 / min(sx, sy) + 0.3)
        precondition((0.80...1.06).contains(count / (sx * sy * area)), "\(label) wrong Caps Lock dot area")
        precondition(abs(painted.minX - expected.minX) <= edgeTolerance && abs(painted.minY - expected.minY) <= edgeTolerance
                     && abs(painted.maxX - expected.maxX) <= edgeTolerance && abs(painted.maxY - expected.maxY) <= edgeTolerance,
                     "\(label) clipped or incorrectly sized Caps Lock dot: \(painted)")
        precondition(abs(sum.x / count - center.x) < 0.8 && abs(sum.y / count - center.y) < 0.8,
                     "\(label) Caps Lock dot misplaced")
    } else {
        precondition(count == 0, "\(label) Caps Lock dot remains after switching off")
    }
}

func checkCapsLock(_ number: Int, _ glyph: String) {
    let hudFrame = hud.panel.frame
    let hudBody = hud.badge.bodyRect
    let sx = hud.badge.bounds.width / KeyArt.canvas.width
    let sy = hud.badge.bounds.height / KeyArt.canvas.height
    precondition(abs(hudBody.minX / sx - 4) < 1 && abs(hudBody.minY / sy) < 1)
    precondition(abs(hudBody.width / sx - 104) < 1 && abs(hudBody.height / sy - 46) < 1)
    let caretFrame = panel.frame
    let caretBody = CaretArt.body.offsetBy(dx: caretFrame.minX, dy: caretFrame.minY)
    let key = NSApp.keyWindow
    let main = NSApp.mainWindow
    let input = active
    func check(_ enabled: Bool) {
        precondition(model.info.capsLock == enabled && active == input)
        precondition(model.info.caretGlyph == glyph && caret.displayedGlyph == glyph)
        precondition(hud.panel.isVisible && hud.panel.frame == hudFrame && !hud.panel.isKeyWindow)
        precondition(hud.badge.bodyRect == hudBody && hud.badge.bounds.contains(hudBody))
        precondition(panel.isVisible && panel.frame == caretFrame && !panel.isKeyWindow)
        precondition(panel.contentView?.bounds.size == CaretArt.size && panel.frame.contains(caretBody))
        precondition(CaretArt.body.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY) == caretBody)
        precondition(NSApp.keyWindow === key && NSApp.mainWindow === main)
        checkDot(hud.badge, canvas: KeyArt.canvas, center: CGPoint(x: 10, y: 10), diameter: 18,
                 enabled: enabled, label: "HUD")
        checkDot(panel.contentView!, canvas: CaretArt.size, center: CGPoint(x: 6.5, y: 6.5), diameter: 13,
                 enabled: enabled, label: "Caret")
    }
    check(false)
    for value in [true, false] {
        model.setCapsLock(value)
        run(0.09)
        check(value)
        if value {
            capture("hud-caps-\(number)", hud.badge)
            capture("caret-caps-\(number)", panel.contentView!)
        }
    }
}

var checkedCaps = Set<Int>()
for (number, glyph) in [(1, "A"), (2, "あ"), (3, "繁"), (4, "简"), (4, "简")] {
    model.performDirect(number)
    run(0.14)
    precondition(caret.displayedGlyph == glyph && panel.isVisible && hud.panel.isVisible)
    capture("caret-\(number)", panel.contentView!)
    if checkedCaps.insert(number).inserted { checkCapsLock(number, glyph) }
}
print("PASS • Caps Lock dot, fixed position and focus on both panels for A, あ, 繁 and 简")
// Test the shared host/IMK panel in isolation. The light overlaps the glyph,
// so resolve both targets through AppKit hit testing, not subview order.
do {
    let parent = CaretPanel(size: CaretArt.size)
    let view = parent.contentView!
    let rect = CapsLockSwitch.caretRect
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let key = NSApp.keyWindow, main = NSApp.mainWindow
    var toggles = 0
    var activations = 0
    parent.onActivateGlyph = { activations += 1 }
    parent.setBadge(CaretArt.image("あ"), capsLock: false)
    parent.onToggleCapsLock = { [weak parent] in
        toggles += 1
        let enabled = !toggles.isMultiple(of: 2)
        parent?.setBadge(CaretArt.image("あ", capsLock: enabled), capsLock: enabled)
    }
    func button(at point: CGPoint) -> NSButton {
        guard let button = view.hitTest(view.convert(point, to: view.superview)) as? NSButton else {
            fatalError("No caret button at \(point)")
        }
        precondition(button.window === parent && button.isEnabled && button.isAccessibilityElement())
        precondition(button.accessibilityLabel()?.isEmpty == false)
        return button
    }
    for index in 0..<2 {
        let point = CGPoint(x: display.visibleFrame.minX + 120, y: display.visibleFrame.minY + 150)
        parent.show(at: point)
        parent.show(at: CGPoint(x: point.x + 26, y: point.y + 42))
        run(0.04)
        let frame = parent.frame
        precondition(!parent.ignoresMouseEvents && !parent.canBecomeKey && !parent.canBecomeMain)
        let control = button(at: center), glyph = button(at: glyphPoint)
        precondition(control.frame == rect && control !== glyph)
        precondition(control.accessibilityLabel() != glyph.accessibilityLabel())
        let before = 2 * index
        clickCaret(parent, at: center)
        precondition(toggles == before + 1 && activations == before && parent.isVisible)
        clickCaret(parent, at: glyphPoint)
        precondition(toggles == before + 1 && activations == before + 1)
        precondition(parent.isVisible && parent.frame == frame)
        checkDot(view, canvas: CaretArt.size, center: CGPoint(x: 6.5, y: 6.5), diameter: 13,
                 enabled: true, label: "Caret after glyph click")
        clickCaret(parent, at: center)
        moveAway(from: control)
        precondition(toggles == before + 2 && activations == before + 1)
        precondition(parent.isVisible && parent.frame == frame)
        checkDot(view, canvas: CaretArt.size, center: CGPoint(x: 6.5, y: 6.5), diameter: 13,
                 enabled: false, label: "Caret after exit")
        clickCaret(parent, at: glyphPoint, dragTo: CGPoint(x: view.bounds.maxX + 20, y: glyphPoint.y))
        precondition(toggles == before + 2 && activations == before + 1)
        precondition(glyph.accessibilityPerformPress())
        eventually("Accessibility press on the unlit glyph") { activations == before + 2 }
        precondition(toggles == before + 2 && parent.isVisible && parent.frame == frame)
        precondition(NSApp.keyWindow === key && NSApp.mainWindow === main)
        parent.dismiss()
        precondition(!parent.isVisible)
        control.performClick(nil)
        glyph.performClick(nil)
        precondition(toggles == before + 2 && activations == before + 2)
    }
    print("PASS • independent caret glyph and light clicks, accessibility, drag cancellation and editor focus")
}
// The host owns a single window. IMK supplies a point, never a click action.
choices.append(integrated)
mock.refresh()
let axOrigin = panel.frame.origin
let imkOrigin = CGPoint(x: axOrigin.x + 110, y: axOrigin.y + 30)
let wrongPoint = CGPoint(x: axOrigin.x - 120, y: axOrigin.y)
func checkSameCaret(_ glyph: String, line: UInt = #line) {
    precondition(caret.panel === panel && panel.isVisible && caret.displayedGlyph == glyph,
                 "line \(line) expected \(glyph), visible=\(panel.isVisible), displayed=\(caret.displayedGlyph ?? "-"), source=\(model.info.caretGlyph ?? "-")")
    precondition(model.info.caretGlyph == glyph)
}
func checkSourceHintHandoff() {
    // An AppKit text view had a 36×35 badge at (320,167) and an 84×77 system
    // indicator at (272,198). Translate that pair to the test display.
    func missWithIndicator(at origin: CGPoint, id: UInt32) {
        let box = CGRect(x: origin.x - 48, y: top - origin.y - 4, width: 84, height: 77)
        let surface = InputHintWindow(id: 1, rect: box.insetBy(dx: -150, dy: -100), level: 0)
        let hint = InputHintWindow(id: id, rect: box, level: Int(CGWindowLevelForKey(.floatingWindow)))
        queryLock.withLock {
            location = nil
            awaitingGeometry = true
            editorWindows = [surface, hint]
        }
    }
    func switchWithMiss(from origin: CGPoint, to glyph: String, id: UInt32) {
        precondition(panel.frame.origin == origin)
        missWithIndicator(at: origin, id: id)
        let before = queryCount
        clickCaret(panel, at: glyphPoint)
        eventually("Source switch did not query the editor") { queryCount > before }
        run(0.05)
        checkSameCaret(glyph)
        precondition(panel.frame.origin == origin,
                     "Switch to \(glyph) replaced measured \(origin) with a window estimate \(panel.frame.origin)")
    }

    model.performDirect(1)
    checkSameCaret("A")
    switchWithMiss(from: axOrigin, to: "あ", id: 2)

    // The very same displacement is real when the editor reports it.
    queryLock.withLock {
        location = CaretAnchor(rect: anchor.rect.offsetBy(dx: 0, dy: -6), field: anchor.field)
        awaitingGeometry = false
    }
    caret.editorChanged(selection: true)
    eventually("Measured six-point AX movement must be followed immediately", within: 0.3) {
        panel.frame.origin == CGPoint(x: axOrigin.x, y: axOrigin.y + 6)
    }

    model.performDirect(3)
    caret.nativePosition(imkOrigin, owner: editorPID)
    switchWithMiss(from: imkOrigin, to: "A", id: 3)

    // A different editor in this process may have no precise geometry at all.
    caret.editorChanged(selection: false)
    missWithIndicator(at: imkOrigin, id: 4)
    clickCaret(panel, at: glyphPoint)
    checkSameCaret("あ")
    eventually("The new editor should accept its own system indicator") {
        panel.frame.origin == CGPoint(x: imkOrigin.x, y: imkOrigin.y + 6)
    }
    queryLock.withLock {
        editorWindows = []
        awaitingGeometry = false
        location = anchor
    }
    caret.editorChanged(selection: false)
    eventually("Return to the measured editor") { panel.frame.origin == axOrigin }
    print("PASS • AX and IMK positions survive switch hints, real motion and new editors still relocate")
}
do {
    let visibility = panel.observe(\.isVisible, options: [.new]) { _, change in
        precondition(change.newValue != false, "The caret must stay visible during handoff")
    }
    defer { visibility.invalidate() }
    model.performDirect(3)
    eventually("Enter traditional Chinese") { active == integrated.id && model.info.caretGlyph == "繁" }
    checkSameCaret("繁")
    caret.nativePosition(imkOrigin, owner: editorPID)
    checkSameCaret("繁")
    precondition(panel.frame.origin == imkOrigin)
    let chineseCount = queryCount
    caret.nativePosition(wrongPoint, owner: editorPID + 1)
    caret.nativePosition(nil, owner: editorPID + 1)
    caret.trigger()
    caret.editorChanged(selection: true)
    run(0.15)
    checkSameCaret("繁")
    precondition(queryCount == chineseCount && panel.frame.origin == imkOrigin)
    caret.nativePosition(nil, owner: editorPID)
    precondition(panel.frame.origin == imkOrigin)
    eventually("Missing IMK geometry must use AX even for Chinese") {
        checkSameCaret("繁")
        return panel.frame.origin == axOrigin && queryCount > chineseCount
    }

    // A late reply from AX must not move the panel away from a fresh IMK point.
    let gate = DispatchSemaphore(value: 0)
    queryLock.withLock { nextGate = gate }
    caret.trigger()
    eventually("AX lookup started") { queryLock.withLock { nextGate == nil } }
    caret.nativePosition(imkOrigin, owner: editorPID)
    gate.signal()
    run(0.15)
    checkSameCaret("繁")
    precondition(panel.frame.origin == imkOrigin)
    eventually("Expired IMK geometry yields to AX", within: 2.6) {
        checkSameCaret("繁")
        return panel.frame.origin == axOrigin
    }
    caret.nativePosition(imkOrigin, owner: editorPID)
    for (number, glyph) in [(1, "A"), (2, "あ")] {
        model.performDirect(number)
        checkSameCaret(glyph)
        caret.nativePosition(wrongPoint, owner: editorPID)
        precondition(panel.frame.origin != wrongPoint)
        eventually("External source regains AX geometry") {
            checkSameCaret(glyph)
            return panel.frame.origin == axOrigin
        }
    }
    checkSourceHintHandoff()
    for (number, chinese) in [(4, "简"), (3, "繁")] {
        model.performDirect(number)
        eventually("Select Chinese output before cycling") { model.info.caretGlyph == chinese }
        caret.nativePosition(imkOrigin, owner: editorPID)
        checkSameCaret(chinese)
        let writes = conversionWriteCount
        clickCaret(panel, at: glyphPoint)
        checkSameCaret("A")
        precondition(active == choices[0].id && mode == (number == 4) && conversionWriteCount == writes)
        for _ in 0..<10 {
            for (destination, glyph) in [(choices[1], "あ"), (integrated, chinese), (choices[0], "A")] {
                clickCaret(panel, at: glyphPoint, settle: 0.025)
                precondition(active == destination.id && mode == (number == 4) && conversionWriteCount == writes)
                checkSameCaret(glyph)
                if destination.isIntegrated {
                    caret.nativePosition(imkOrigin, owner: editorPID)
                    precondition(panel.frame.origin == imkOrigin)
                } else {
                    caret.nativePosition(wrongPoint, owner: editorPID)
                    precondition(panel.frame.origin != wrongPoint)
                }
            }
        }
        print("PASS • 30 rapid clicks A → あ → \(chinese) → A, zero conversion writes")
    }
    print("PASS • one IMK/AX panel, stale positions ignored")
    model.performDirect(3)
    caret.nativePosition(imkOrigin, owner: editorPID)
    queryLock.withLock { allowed = false }
    caret.refreshAccess()
    eventually("No AX permission") { !model.caretTrusted }
    checkSameCaret("繁")
    precondition(panel.frame.origin == imkOrigin)
    let beforeNative = queryCount
    caret.nativePosition(wrongPoint, owner: editorPID)
    caret.trigger()
    run(0.15)
    checkSameCaret("繁")
    precondition(panel.frame.origin == wrongPoint && queryCount == beforeNative)
    queryLock.withLock { allowed = true }
    caret.refreshAccess()
    eventually("Restore AX permission") { model.caretTrusted }
    caret.nativePosition(nil, owner: editorPID)
    eventually("AX follows IMK on the same panel") {
        checkSameCaret("繁")
        return panel.frame.origin == axOrigin
    }
}
choices.removeLast()
active = choices[2].id
mock.refresh()
run(0.15)
print("PASS • IMK handoff, timeout, late reports, English and Japanese caret recovery")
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

// An editor may briefly lose geometry while still owning the same field.
let previousFrame = panel.frame
let beforeRetry = queryCount
queryLock.withLock { location = nil; awaitingGeometry = true }
caret.trigger(retry: true)
eventually("Pending geometry must preserve the last frame") { queryCount > beforeRetry }
run(0.08)
precondition(panel.isVisible && panel.frame == previousFrame)
queryLock.withLock { awaitingGeometry = false }
shiftCaret(70)
eventually("Position should update without blinking", within: 0.7) {
    precondition(panel.isVisible)
    return abs(panel.frame.minX - originalX - 70) <= 1
}
print("PASS • same editor keeps its last frame until a replacement caret is located")

let beforeFocus = queryCount
let lastEditorFrame = panel.frame
queryLock.withLock { location = nil }
caret.editorChanged(selection: false)
checkSameCaret("简")
eventually("First lookup after focus change") {
    checkSameCaret("简")
    return queryCount > beforeFocus
}
run(0.065)
checkSameCaret("简")
precondition(panel.frame == lastEditorFrame)
shiftCaret(0)
eventually("Retry when the newly focused editor becomes available", within: 0.75) {
    checkSameCaret("简")
    return queryCount >= beforeFocus + 2 && abs(panel.frame.minX - originalX) <= 1
}
// Neither an extended blur nor a transient lack of a frontmost PID
// authorizes tearing down the panel. A confirmed new owner does.
let held = panel.frame
queryLock.withLock { location = nil }
caret.editorChanged(selection: false)
run(1.35)
checkSameCaret("简")
precondition(panel.frame == held)
front = nil
run(0.35)
checkSameCaret("简")
front = editorPID + 1
eventually("A different foreground application owns the screen") { !panel.isVisible && caret.displayedGlyph == nil }
shiftCaret(0)
print("PASS • blur through retries and idle polling, transient missing PID and confirmed app change")
front = editorPID
let beforeSecure = queryCount
secure = true
caret.trigger()
run(0.15)
precondition(panel.isVisible && queryCount == beforeSecure && caret.displayedGlyph == "简")
let corner = panel.frame.origin
precondition(abs(corner.x - originalX) > 10)
queryLock.withLock { securePosition = .located(anchor) }
caret.trigger()
eventually("Protected field geometry must take priority over corner") {
    panel.isVisible && abs(panel.frame.minX - originalX) < 1
}
precondition(queryCount == beforeSecure)
queryLock.withLock { securePosition = .protected }
secure = false

func delayedResponse(_ description: String, change: () -> Void) {
    let gate = DispatchSemaphore(value: 0)
    queryLock.withLock { nextGate = gate }
    caret.trigger()
    eventually("Waiting for pending AX lookup: \(description)") { queryLock.withLock { nextGate == nil } }
    change()
    gate.signal()
    run(0.19)
    if secure {
        precondition(panel.isVisible && panel.frame.origin == corner && caret.displayedGlyph == "简", description)
    } else {
        precondition(!panel.isVisible && caret.displayedGlyph == nil, description)
    }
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
secure = true
caret.trigger()
eventually("Secure Input without accessibility still shows input status") {
    panel.isVisible && panel.frame.origin == corner && caret.displayedGlyph == "简"
}
precondition(queryCount == afterRevoke)
secure = false
caret.stop()
print("PASS • focus retry, missing focus, secure entry, stale replies, disabling and access revocation")
model.stop()
hud.panel.orderOut(nil)
print(
    "PASS • app menu, source and conversion clicks, persistent badge dimensions, あ → ㄅ → A → あ, settings & bounds"
)
