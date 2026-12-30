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
