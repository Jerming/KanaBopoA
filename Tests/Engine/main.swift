import AppKit
import Carbon

func runUntil(_ timeout: TimeInterval = 0.5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
    return condition()
}

let us = InputChoice(id: "com.apple.keylayout.US", name: "US", symbol: "英")
let ja = InputChoice(id: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", name: "日本語", symbol: "日")
let mc = InputChoice(id: "org.openvanilla.inputmethod.McBopomofo.McBopomofo.Bopomofo", name: "小麥注音", symbol: "注")
var choices = [us, ja, mc]
for source in choices { precondition(InputChoice.symbol(for: source.id) == source.symbol) }
precondition(!ja.isMcBopomofo && mc.isMcBopomofo)
precondition(InputChoice.symbol(for: "com.apple.inputmethod.TCIM.Zhuyin") == "注")
precondition(InputChoice.symbol(for: "com.apple.inputmethod.SCIM.ITABC") == "拼")
precondition(InputChoice.symbol(for: "com.apple.keylayout.French", language: "fr") == "FR")
precondition(InputEngine.nextID(in: [], after: nil) == nil)
precondition(InputEngine.nextID(in: choices, after: mc.id) == us.id)
precondition(InputEngine.nextID(in: choices, after: nil) == us.id)
precondition(InputEngine.nextID(in: choices, after: "unknown") == us.id)
var id: String? = ja.id
var calls = 0
var rejected = false
let testFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
try Data("off".utf8).write(to: testFile, options: .atomic)
defer { try? FileManager.default.removeItem(at: testFile) }
let backend = InputEngine.Backend(
    enabledSources: { choices },
    currentID: { id },
    select: { next in
        calls += 1
        if rejected { return false }
        id = next
        return true
    },
    readSimplified: {
        switch try? String(contentsOf: testFile, encoding: .utf8) {
        case "off": return false
        case "on": return true
        default: return nil
        }
    }
)
var notifications = 0
let engine = InputEngine(backend: backend)
engine.onChange = {
    precondition(Thread.isMainThread)
    notifications += 1
}
engine.enableConversion(true)
engine.start()
engine.start()
precondition(engine.sources == choices && engine.current == ja)
precondition(runUntil { engine.simplified == false })
precondition(engine.next() && engine.isMcBopomofo)
precondition(engine.next() && engine.current == us)
precondition(!engine.select("not.enabled") && calls == 2)
rejected = true
precondition(!engine.select(mc.id) && engine.current == us)
rejected = false
try Data("on".utf8).write(to: testFile, options: .atomic)
engine.refresh()
precondition(runUntil { engine.simplified == true })
try Data("off".utf8).write(to: testFile, options: .atomic)
engine.refresh()
precondition(runUntil { engine.simplified == false })
id = mc.id
precondition(runUntil(3.5) { engine.current == mc })
choices = [mc]
engine.refresh()
precondition(engine.sources == [mc])
try Data("unknown".utf8).write(to: testFile, options: .atomic)
engine.refresh()
precondition(runUntil { engine.simplified == nil })
engine.stop()
engine.stop()
let before = notifications
try Data("on".utf8).write(to: testFile, options: .atomic)
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
precondition(notifications == before && !engine.next())
engine.start()
precondition(runUntil { engine.simplified == true })
engine.stop()
print("PASS • mappings, selection, wrap, rejected/invalid, replacement x3, fallback, nil, restart")

var inputID = us.id
let modeLock = NSLock()
var storedMode: Bool? = false
var simplified: Bool? {
    get { modeLock.withLock { storedMode } }
    set { modeLock.withLock { storedMode = newValue } }
}
var writes = 0
var allowSelection = true
let directEngine = InputEngine(
    backend: .init(
        enabledSources: { [mc, us, ja] }, currentID: { inputID },
        select: { new in
            if !allowSelection { return false }
            inputID = new
            return true
        }, readSimplified: { simplified },
        setSimplified: { value in
            writes += 1
            simplified = value
            return true
        }))
directEngine.start()
precondition(!directEngine.conversionEnabled && directEngine.simplified == nil)
precondition(directEngine.toggleConversion() == .unavailable && directEngine.direct(3) == .unavailable)
precondition(writes == 0 && inputID == us.id)
directEngine.enableConversion(true)
for src in [us, ja, mc] {
    for prev in [true, false] {
        for key in 1...4 {
            inputID = src.id
            simplified = prev
            directEngine.refresh()
            precondition(directEngine.direct(key) == .ok)
            let expectedID = [us, ja, mc, mc][key - 1].id
            let expectedMode = key < 3 ? prev : key == 4
            precondition(inputID == expectedID && simplified == expectedMode)
            precondition(directEngine.direct(key) == .ok)
            precondition(inputID == expectedID && simplified == expectedMode)
            precondition(
                runUntil { directEngine.simplified == expectedMode && directEngine.current?.id == expectedID })
        }
    }
}
// Each toggle must read the live preference, even if the HUD still shows an older value.
precondition(directEngine.direct(3) == .ok)
precondition(runUntil { directEngine.simplified == false })
simplified = true
precondition(directEngine.toggleConversion() == .ok && simplified == false)
for source in [us, ja, mc] {
    inputID = source.id
    // Do not spin the run loop between clicks. Cached mode updates may still be queued.
    for expected in [true, false, true, false] {
        precondition(directEngine.toggleConversion() == .ok)
        precondition(inputID == mc.id && simplified == expected)
    }
}
precondition(runUntil { directEngine.current == mc && directEngine.simplified == false })
simplified = nil
let beforeUnknown = writes
precondition(directEngine.toggleConversion() == .modeUnavailable)
precondition(writes == beforeUnknown && simplified == nil)
simplified = false
allowSelection = false
inputID = us.id
let previousWrites = writes
precondition(directEngine.toggleConversion() == .refused && writes == previousWrites)
precondition(directEngine.direct(4) == .refused && writes == previousWrites)
precondition(directEngine.direct(0) == .unavailable)
directEngine.enableConversion(false)
precondition(directEngine.simplified == nil && directEngine.direct(4) == .unavailable)
precondition(directEngine.toggleConversion() == .unavailable && writes == previousWrites)
directEngine.stop()
print(
    "PASS • 24 starting states, repeated Fn+1…4, rapid conversion toggles, stale and unknown modes, refused selection"
)

// Integrated and standalone McBopomofo can both be registered in macOS.
// Exercise all routing with memory-only backends, never live TIS sources.
func testIntegratedRouting() {
    let domain = InputChoice.integratedDomain
    let ime = InputChoice(id: domain + ".KanaBopoA.Bopomofo", name: "あㄅA 注音", symbol: "注",
                          bundleID: domain, modeID: domain + ".Bopomofo")
    let plain = InputChoice(id: domain + ".PlainBopomofo", name: "傳統注音", symbol: "注")
    // The mode may appear on its own before the system approves the parent.
    precondition(!ime.usable(in: []) && !ime.usable(in: [ime.id, InputChoice.mcDomain]))
    precondition(!plain.usable(in: [ime.id]) && ime.usable(in: [domain]))
    precondition(us.usable(in: []) && ja.usable(in: []) && mc.usable(in: []))
    let oldPlain = InputChoice(id: InputChoice.mcDomain + ".PlainBopomofo", name: "傳統注音", symbol: "注")
    let unrelated = InputChoice(id: domain + "Extra.Bopomofo", name: "Other", symbol: "注")
    let foreign = InputChoice(id: ime.id, name: "Other", symbol: "注", bundleID: "example.unrelated")
    precondition(ime.isMcBopomofo && ime.isIntegrated && !ime.isPlain)
    precondition(plain.isIntegrated && plain.isPlain && oldPlain.isPlain && !oldPlain.isIntegrated)
    precondition(InputChoice.symbol(for: ime.id) == "注" && InputChoice.symbol(for: plain.id) == "注")
    precondition(!unrelated.isMcBopomofo && !foreign.isMcBopomofo && !mc.isIntegrated)

    var list = [us, mc, oldPlain, ja, plain, ime]
    var selected = us.id
    let lock = NSLock()
    var legacy: Bool? = true
    var integrated: Bool = false
    var legacyWrites = 0, integratedWrites = 0
    var refuse = false
    var engineBackend = InputEngine.Backend(
        enabledSources: { list }, currentID: { selected },
        select: { new in
            if refuse { return false }
            selected = new
            return true
        }, readSimplified: { lock.withLock { legacy } },
        setSimplified: { new in
            legacyWrites += 1
            lock.withLock { legacy = new }
            return true
        }, integrated: .init(
            read: { lock.withLock { integrated } },
            write: { new in
                integratedWrites += 1
                lock.withLock { integrated = new }
                return true
            }))
    let engine = InputEngine(backend: engineBackend)
    engine.enableConversion(true)
    engine.start()
    precondition(engine.hasIntegrated && engine.canDirectConversion && engine.sources == list)
    precondition(engine.conversionTarget == ime && engine.cyclingSources == [us, ime, ja])
    precondition(engine.menuSources == engine.cyclingSources && engine.menuSelectionID == us.id)
    precondition(runUntil { engine.simplified == false })
    precondition(engine.next() && selected == ime.id)
    precondition(engine.next() && selected == ja.id)
    precondition(engine.next() && selected == us.id)
    precondition(engine.select(mc.id) && runUntil { engine.simplified == true })
    precondition(engine.current == mc && engine.menuSelectionID == ime.id)
    precondition(engine.next() && selected == ja.id && runUntil { engine.simplified == false })
    precondition(engine.menuSelectionID == ja.id)
    precondition(engine.select(mc.id) && runUntil { engine.simplified == true })
    // Toggle in the legacy source inverts the visible mode and writes only
    // the integrated one, even when it already has the requested state.
    precondition(engine.toggleConversion() == .ok && selected == ime.id)
    precondition(runUntil { engine.simplified == false } && integratedWrites == 1 && legacyWrites == 0)
    for src in list {
        selected = src.id
        engine.refresh()
        precondition(engine.current == src)
        precondition(engine.menuSelectionID == (src.isMcBopomofo ? ime.id : src.id))
        for key in [4, 4, 3, 3] {
            precondition(engine.direct(key) == .ok && selected == ime.id)
            precondition(lock.withLock { integrated == (key == 4) && legacy == true })
        }
    }
    lock.withLock { legacy = nil }
    selected = mc.id
    engine.refresh()
    precondition(engine.simplified == nil && engine.canDirectConversion)
    precondition(engine.toggleConversion() == .ok && selected == ime.id && lock.withLock { integrated })
    precondition(legacyWrites == 0)
    refuse = true
    selected = mc.id
    let before = integratedWrites
    precondition(engine.direct(3) == .refused && integratedWrites == before && legacyWrites == 0)
    refuse = false
    // Preferences follow changes to the enabled list while English is active.
    lock.withLock { legacy = false }
    selected = us.id
    list = [us, ja, mc, plain]
    engine.refresh()
    precondition(engine.conversionTarget == plain && runUntil { engine.simplified == true })
    precondition(engine.menuSources == [us, ja, plain])
    list = [us, ja, oldPlain, mc]
    engine.refresh()
    precondition(!engine.hasIntegrated && engine.conversionTarget == mc)
    precondition(engine.menuSources == list && engine.cyclingSources == list)
    precondition(engine.select(oldPlain.id) && engine.menuSelectionID == oldPlain.id)
    precondition(runUntil { engine.simplified == false })
    precondition(engine.direct(4) == .ok && selected == mc.id && legacyWrites == 1)
    lock.withLock { integrated = false }
    list = [ime, us, ja, mc]
    selected = ja.id
    engine.refresh()
    precondition(engine.cyclingSources == [ime, us, ja] && runUntil { engine.simplified == false })
    list = [us, ja, unrelated]
    engine.refresh()
    precondition(engine.menuSources == list && engine.menuSelectionID == ja.id)
    selected = mc.id
    engine.refresh()
    precondition(engine.menuSelectionID == nil)
    precondition(!engine.canDirectConversion && engine.simplified == nil && engine.direct(3) == .unavailable)
    // Only the explicit Fn action changes the script. Leave and re-enter
    // Zhuyin in either source order, including when a language is absent.
    let priorLegacyWrites = legacyWrites
    for route in [[us, ja, ime], [ja, us, ime], [us, ime], [ja, ime]] {
        list = route
        engine.refresh()
        for (key, mode) in [(4, true), (3, false)] {
            let prior = integratedWrites
            precondition(engine.direct(key) == .ok && selected == ime.id)
            precondition(integratedWrites == prior + 1 && runUntil { engine.simplified == mode })
            for target in route {
                precondition(engine.next() && selected == target.id && engine.current == target)
                precondition(integratedWrites == prior + 1 && legacyWrites == priorLegacyWrites)
                precondition(lock.withLock { integrated == mode } && engine.simplified == mode)
            }
        }
    }
    engine.stop()

    // A reply from the old engine must not repaint the new engine's badge.
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    var delayed = engineBackend
    delayed.readSimplified = {
        started.signal()
        guard release.wait(timeout: .now() + 2) == .success else { return nil }
        return true
    }
    list = [mc, ime]
    selected = mc.id
    let slow = InputEngine(backend: delayed)
    slow.onChange = { [weak slow] in
        if slow?.current == ime { precondition(slow?.simplified != true) }
    }
    slow.enableConversion(true)
    slow.start()
    precondition(started.wait(timeout: .now() + 2) == .success)
    precondition(slow.select(ime.id))
    release.signal()
    precondition(runUntil { slow.simplified == false })
    slow.stop()

    // A missing integrated backend must never fall through to the old domain.
    list = [mc, ime]
    engineBackend.integrated = nil
    let offline = InputEngine(backend: engineBackend)
    offline.enableConversion(true)
    offline.start()
    precondition(!offline.canDirectConversion && offline.direct(4) == .modeUnavailable)
    precondition(offline.simplified == nil && legacyWrites == 1)
    offline.stop()
}
testIntegratedRouting()
print("PASS • integrated selection, domain isolation, menu checkmarks, coexistence and enable/disable")

// Only exercise the preference storage in an isolated test domain. Never
// dispatch an action to a running input method or touch its preferences.
func testEngineOptions() {
    let domain = "local.KanaBopoA.TemporaryTest." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let keys: [(InputEngine.EngineOption, String)] = [
        (.halfWidth, "HalfWidthPunctuationEnable"), (.associated, "AssociatedPhrasesEnabled")
    ]
    for (option, key) in keys {
        precondition(option.preference.domain == InputChoice.integratedDomain && option.preference.key == key)
        let flag = InputEngine.BooleanPreference(domain: domain, key: key)
        precondition(flag.read(initial: false) == false && flag.read() == nil)
        precondition(flag.toggle() && flag.read() == true)
        precondition(flag.toggle() && flag.read() == false)
        defaults.set("invalid", forKey: key)
        defaults.synchronize()
        precondition(flag.read(initial: false) == nil && !flag.toggle())
        precondition(defaults.string(forKey: key) == "invalid")
    }
    precondition(InputEngine.readConversion(domain: domain) == nil)
}
testEngineOptions()
print("PASS • integrated preference keys, first use, repeated toggles and invalid values in a test domain")
