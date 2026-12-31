import AppKit
import ApplicationServices

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.finishLaunching()
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 630, height: 220), styleMask: [.borderless], backing: .buffered, defer: true)
let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 630, height: 220))
text.isRichText = false
text.isEditable = true
text.isSelectable = true
text.isAutomaticTextReplacementEnabled = false
text.isAutomaticSpellingCorrectionEnabled = false
text.isAutomaticLinkDetectionEnabled = false
text.isContinuousSpellCheckingEnabled = false
text.isGrammarCheckingEnabled = false
text.isAutomaticDataDetectionEnabled = false
text.isAutomaticDashSubstitutionEnabled = false
text.isAutomaticQuoteSubstitutionEnabled = false
window.contentView = text
precondition(window.makeFirstResponder(text) && !window.isVisible && !app.isActive)

// Exercise the same transaction as the AX transport, using a real local
// text view that never becomes key or interacts with other applications.
struct NativeEditor: TailEditor {
    let view: NSTextView
    let count: Int
    let selection: NSRange
    var focus: () -> Bool = { true }
    var afterSelection: () -> Void = {}
    var acceptWithoutWriting = false
    var supportsDirectWrite = true
    var fallback: (String) -> Bool = { _ in fatalError("unexpected secondary delivery") }
    func insertUnicode(_ value: String) -> Bool { fallback(value) }
    init(_ view: NSTextView) {
        self.view = view
        count = view.accessibilityNumberOfCharacters()
        selection = view.accessibilitySelectedTextRange()
    }
    var isWritable: Bool { view.isEditable }
    func refreshed() -> Self? { focus() ? Self(view) : nil }
    func text(_ range: NSRange) -> String? { view.accessibilityString(for: range) }
    func matches(_ expected: NSRange) -> Bool {
        guard let current = refreshed() else { return false }
        return current.count == count && current.selection == expected
    }
    func select(_ range: NSRange) -> Bool {
        view.setAccessibilitySelectedTextRange(range)
        if range.length > 0 { afterSelection() }
        return true
    }
    func write(_ value: String) -> Bool {
        precondition(isWritable && focus())
        if !supportsDirectWrite { return insertUnicode(value) }
        if !acceptWithoutWriting { view.setAccessibilitySelectedText(value) }
        return true
    }
}

precondition(RecoveryAccess(trusted: false, postEvents: true) == .unavailable)
precondition(RecoveryAccess(trusted: true, postEvents: false) == .directOnly)
precondition(RecoveryAccess(trusted: true, postEvents: true).notice == nil)
for select in [false, true] {
    for post in [false, true] {
        precondition(RecoveryAccess.allowsEditing(selection: select, text: true,
                                                 explicitlyEditable: false, postEvents: post) == select)
        precondition(!RecoveryAccess.allowsEditing(selection: select, text: false,
                                                  explicitlyEditable: false, postEvents: post))
        precondition(RecoveryAccess.allowsEditing(selection: select, text: false,
                                                 explicitlyEditable: true, postEvents: post) == (select && post))
    }
}
precondition(EditField.ordinary(kAXTextAreaRole, nil, false))
precondition(EditField.ordinary(kAXTextFieldRole, "AXStandardTextField", false))
precondition(!EditField.ordinary(kAXTextFieldRole, kAXSecureTextFieldSubrole, false))
precondition(!EditField.ordinary(kAXTextAreaRole, nil, true))
precondition(!EditField.ordinary(kAXTextFieldRole, "AXSearchField", false))
precondition(!EditField.ordinary(kAXStaticTextRole, nil, false))
for unsafe in ["@", ":", "/", "-", "_", ".", "a", "4", "#"] {
    precondition(!InsertionRun.boundary(unsafe))
}
let detector = try LayoutDetector.bundled()
// Japanese needs an enabled native Romaji source. Avoid substituting an
// arbitrary third-party Japanese input method or changing Chinese mode.
let us = InputChoice(id: "com.apple.keylayout.US", name: "U.S.", symbol: "英")
let ja = InputChoice(id: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", name: "日本語", symbol: "日")
let other = InputChoice(id: "test.jp", name: "日本語", symbol: "日")
let zh = InputChoice(id: InputChoice.integratedDomain + ".KanaBopoA.Bopomofo", name: "小古", symbol: "注")
let plain = InputChoice(id: InputChoice.integratedDomain + ".PlainBopomofo", name: "傳統", symbol: "注")
for caps in [false, true] {
    precondition(RecoverySource.accepts(us, capsLock: caps))
    precondition(RecoverySource.accepts(zh, capsLock: caps) == caps)
    precondition(RecoverySource.accepts(ja, capsLock: caps) == caps)
    precondition(!RecoverySource.accepts(other, capsLock: caps))
    precondition(!RecoverySource.accepts(plain, capsLock: caps))
    precondition(!RecoverySource.accepts(nil, capsLock: caps))
}
var sources = [us, other, zh]
let engine = InputEngine(backend: .init(enabledSources: { sources }, currentID: { us.id },
                                        select: { _ in fatalError("no actual selection in a lookup test") },
                                        readSimplified: { nil }))
engine.start()
let hiragana = RecoveredText.detect("aiueo", using: detector, standard: false, simplified: true)
precondition(hiragana == .japanese("あいうえお"))
precondition(hiragana?.target(in: engine) == nil)
sources.append(ja)
engine.refresh()
precondition(hiragana?.target(in: engine)?.id == ja.id)
precondition(RecoveredText.detect("SU3CLA87", using: detector, standard: true, simplified: false) == .zhuyin("你好嗎"))
precondition(RecoveredText.detect("AIUEO", using: detector, standard: false, simplified: false) == .japanese("あいうえお"))
let cn = RecoveredText.detect("su3cla87", using: detector, standard: true, simplified: true)
precondition(cn == .zhuyin("你好吗") && cn?.target(in: engine)?.id == zh.id)
precondition(RecoveredText.detect("su3cla87", using: detector, standard: false, simplified: true) == nil)
for text in ["to", "no", "go", "hello", "https://example.com/aiueo", "sushi", "Tokyo"] {
    precondition(RecoveredText.detect(text, using: detector, standard: true, simplified: false) == nil)
}
// Exercise the completion path with a fake lock. Never change a user's keyboard.
var lockWrites = 0
func turnOff() -> Bool { lockWrites += 1; return true }
for raw in ["su3cla87", "SU3CLA87"] {
    let match = RecoveredText.detect(raw, using: detector, standard: true, simplified: false)!
    let result = match.finish(from: zh.id, to: zh, capsLock: true, turnOff: turnOff)
    precondition(result.contains("已關閉"))
}
precondition(lockWrites == 2)
for (source, target, caps) in [(us, zh, true), (ja, zh, true), (zh, zh, false),
                               (other, other, true), (plain, plain, true)] {
    _ = cn!.finish(from: source.id, to: target, capsLock: caps, turnOff: turnOff)
}
_ = hiragana!.finish(from: ja.id, to: ja, capsLock: true, turnOff: turnOff)
_ = hiragana!.finish(from: zh.id, to: ja, capsLock: true, turnOff: turnOff)
precondition(lockWrites == 2)
let failed = cn!.finish(from: zh.id, to: zh, capsLock: true) { false }
precondition(failed.contains("請確認"))
precondition(cn!.finish(from: zh.id, to: zh, capsLock: true, turnOff: turnOff).contains("已關閉"))
precondition(lockWrites == 3)
print("Passed Caps Lock recovery for lowercase, uppercase, simplified, failure and unchanged sources")
engine.stop()
let raw = "su3cla87"
let word = detector.detect(raw)!.word
precondition(word == "你好嗎")
let simplified = word.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false)
precondition(simplified == "你好吗")
precondition(InsertionRun.token(raw, afterBoundary: false) == nil)
precondition(InsertionRun.token("  " + raw, afterBoundary: true) == raw)
var run = InsertionRun()
run.observe(8, now: 1) // paste
precondition(!run.eligible)
for i in 9...12 { run.observe(i, now: Double(i) / 5) }
precondition(!run.eligible)
run.observe(13, now: 6) // long gap
precondition(!run.eligible && run.start == 12)
run.observe(11, now: 6.1) // deletion
precondition(run.start == 11 && !run.eligible)
for i in 12...38 { run.observe(i, now: Double(i)) }
precondition(run.eligible && run.range.length == 27)
precondition(!run.settled(at: 38.05) && run.settled(at: 38.31) && !run.settled(at: 40))
var batched = InsertionRun()
for (i, n) in [2, 6, 8].enumerated() { batched.observe(n, now: Double(i) * 0.1) }
precondition(!batched.settled(at: 0.30) && batched.settled(at: 0.39))
precondition(batched.range == NSRange(location: 0, length: 8))
batched.observe(16, now: 0.5)
precondition(!batched.eligible)
let longLine = String(repeating: "a", count: 26) + "?"
precondition(InsertionRun.token(longLine, afterBoundary: true) == longLine)
for i in 39...47 { run.observe(i, now: Double(i)) }
let prefixed = "greeting " + longLine
precondition(run.eligible && run.range.length == 36)
precondition(InsertionRun.token(prefixed, afterBoundary: true) == prefixed)
run.observe(48, now: 48)
precondition(!run.eligible && run.range.length == 37)
precondition(InsertionRun.token(prefixed + "?", afterBoundary: true) == nil)

func reset(_ content: String) {
    text.string = content
    text.setSelectedRange(NSRange(location: content.utf16.count, length: 0))
}
for prefix in ["", "前綴！", "𠮷 👩🏽‍💻 中\n"] {
    for (input, output) in [(raw, word), (raw, simplified!), ("aiueo", "あいうえお"), ("AIUEO", "あいうえお"), ("SU3CLA87", word)] {
        reset(prefix)
        run.reset(text.accessibilityNumberOfCharacters())
        for (i, char) in input.enumerated() {
            text.insertText(String(char), replacementRange: NSRange(location: NSNotFound, length: 0))
            run.observe(text.accessibilityNumberOfCharacters(), now: Double(i) * 0.1)
        }
        let boundary = run.start == 0 || InsertionRun.boundary(
            text.accessibilityString(for: NSRange(location: run.start - 1, length: 1)) ?? "")
        precondition(run.eligible && boundary)
        let editor = NativeEditor(text)
        precondition(InsertionRun.token(editor.text(run.range)!, afterBoundary: boundary) == input)
        precondition(editor.replace(input, with: output, while: { true }))
        let modified = NativeEditor(text)
        precondition(text.string == prefix + output && modified.atEnd)
        precondition(modified.replace(output, with: input, while: { true }))
        precondition(text.string == prefix + input && NativeEditor(text).atEnd)
    }
}
// Rich editors can acknowledge the AX write while ignoring its value.
// A fallback must prove the original selection was untouched, once.
reset(raw)
var web = NativeEditor(text)
web.acceptWithoutWriting = true
var deliveries = 0
web.fallback = { newText in
    precondition(text.accessibilitySelectedText() == raw)
    deliveries += 1
    text.setAccessibilitySelectedText(newText)
    return true
}
precondition(web.replace(raw, with: word, while: { true }))
precondition(deliveries == 1 && text.string == word && NativeEditor(text).atEnd)
reset(raw)
web.fallback = { _ in deliveries += 1; return false }
precondition(!web.replace(raw, with: word, while: { true }))
precondition(deliveries == 2 && text.string == raw && NativeEditor(text).atEnd)
web.supportsDirectWrite = false
web.fallback = { _ in deliveries += 1; return true } // successful event, no change
precondition(!web.replace(raw, with: word, while: { true }))
precondition(deliveries == 3 && text.string == raw && NativeEditor(text).atEnd)
web.supportsDirectWrite = true
var checks = 0
precondition(!web.replace(raw, with: word, while: { checks += 1; return checks <= 2 }))
precondition(deliveries == 3 && text.string == raw && NativeEditor(text).atEnd)
reset(raw)
let initial = NativeEditor(text)
text.isEditable = false
precondition(!initial.replace(raw, with: word, while: { true }))
text.isEditable = true
text.setSelectedRange(NSRange(location: 1, length: 0))
precondition(!initial.replace(raw, with: word, while: { true }))
precondition(!NativeEditor(text).replace(raw, with: word, while: { true }))
text.setSelectedRange(NSRange(location: 1, length: 2))
precondition(!NativeEditor(text).replace(raw, with: word, while: { true }))
reset(raw)
var calls = 0
precondition(!initial.replace(raw, with: word, while: { calls += 1; return calls == 1 }))
precondition(text.string == raw && NativeEditor(text).atEnd)
var stale = NativeEditor(text)
var focused = true
stale.focus = { focused }
stale.afterSelection = { focused = false }
precondition(!stale.replace(raw, with: word, while: { true }))
precondition(text.string == raw)
reset(raw)
var raced = NativeEditor(text)
raced.afterSelection = {
    text.string = "abcdefgh"
    text.setSelectedRange(NSRange(location: 0, length: 8))
}
precondition(!raced.replace(raw, with: word, while: { true }))
precondition(text.string == "abcdefgh")
reset(word)
let undo = NativeEditor(text)
reset("新內容")
precondition(!undo.replace(word, with: raw, while: { true }))
reset(word + "！")
precondition(!undo.replace(word, with: raw, while: { true }))
precondition(!app.isActive && !window.isVisible)
print("Passed native layout recovery, traditional/simplified undo, secure roles, focus and stale-edit guards")
