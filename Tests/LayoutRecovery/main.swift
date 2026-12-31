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
    private(set) var count: Int
    private(set) var selection: NSRange
    var focus: () -> Bool = { true }
    var beforeRefresh: () -> Void = {}
    var onRead: (NSRange) -> Bool = { _ in true }
    var onSelection: (NSRange) -> Void = { _ in }
    var afterSelection: () -> Void = {}
    var onWrite: ((String) -> Bool)?
    init(_ view: NSTextView) {
        self.view = view
        count = view.accessibilityNumberOfCharacters()
        selection = view.accessibilitySelectedTextRange()
    }
    var isWritable: Bool { view.isEditable }
    func refreshed() -> Self? {
        guard focus() else { return nil }
        beforeRefresh()
        var snapshot = self  // Retain all faults across transaction phases.
        snapshot.count = view.accessibilityNumberOfCharacters()
        snapshot.selection = view.accessibilitySelectedTextRange()
        return snapshot
    }
    func text(_ range: NSRange) -> String? {
        guard focus(), onRead(range) else { return nil }
        return view.accessibilityString(for: range)
    }
    func matches(_ expected: NSRange) -> Bool {
        guard let current = refreshed() else { return false }
        return current.count == count && current.selection == expected
    }
    func select(_ range: NSRange) -> Bool {
        precondition(focus())
        if range.length > 0 { onSelection(range) }
        view.setAccessibilitySelectedTextRange(range)
        if range.length > 0 { afterSelection() }
        return true
    }
    func write(_ value: String) -> Bool {
        precondition(isWritable && focus())
        if !value.isEmpty {
            precondition(view.accessibilitySelectedTextRange() ==
                         NSRange(location: view.accessibilityNumberOfCharacters(), length: 0))
        }
        if let onWrite { return onWrite(value) }
        view.setAccessibilitySelectedText(value)
        return true
    }
}

precondition(EditField.ordinary(kAXTextAreaRole, nil, false))
precondition(EditField.ordinary(kAXTextFieldRole, "AXStandardTextField", false))
precondition(!EditField.ordinary(kAXTextFieldRole, kAXSecureTextFieldSubrole, false))
precondition(!EditField.ordinary(kAXTextAreaRole, nil, true))
precondition(!EditField.ordinary(kAXTextFieldRole, "AXSearchField", false))
precondition(!EditField.ordinary(kAXStaticTextRole, nil, false))
precondition(EditField.keyText("ab\u{a0}c\u{a0}", textArea: true) == "ab\u{a0}c ")
precondition(EditField.keyText("ab\u{a0}", textArea: false) == "ab\u{a0}")
precondition(EditField.keyText("ab\u{200b}", textArea: true) == "ab\u{200b}")
let lineStart = CGRect(x: 10, y: 10, width: 2, height: 23)
let lineEnd = CGRect(x: 410, y: 11, width: 2, height: 24)
precondition(EditField.emptyLineGeometry(lineStart, .zero, lineEnd))
precondition(!EditField.emptyLineGeometry(lineStart, lineStart, lineEnd))
precondition(!EditField.emptyLineGeometry(lineStart, .zero, lineStart))
precondition(!EditField.emptyLineGeometry(lineStart, .zero, lineEnd.offsetBy(dx: 0, dy: 50)))
precondition(!EditField.emptyLineGeometry(lineStart, CGRect(x: 10, y: 10, width: 13, height: 23),
                                         lineStart.offsetBy(dx: 13, dy: 0)))
// Validate the wire format without contacting an application.
func acceptsRequest(_ value: String, start: Int = -1, length: Int = 0, age: Double = 0) -> Bool {
    NativeTransport.Request(editor: getpid() + 1111, stamp: ProcessInfo.processInfo.systemUptime - age,
                            text: value, start: start, length: length).valid
}
precondition(acceptsRequest("春天！") && acceptsRequest("abc 34"))
precondition(!acceptsRequest("a\nb") && !acceptsRequest(String(repeating: "a", count: 37)))
precondition(!acceptsRequest("春天", age: 1) && !acceptsRequest("春天", age: -1))
precondition(!acceptsRequest("春天", start: 0, length: 3))
precondition(!acceptsRequest("") && !acceptsRequest("", start: 0))
precondition(acceptsRequest("", start: 3, length: 36))
precondition(!acceptsRequest("", start: Int(Int32.max), length: 1))
precondition(!acceptsRequest("", start: 1, length: 37))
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
// Never expose the old suffix as a selection until both strings are present.
// Check the same ordering for recovery and undo, including UTF-16 offsets.
let prefix = "🧑🏽‍💻 前文𠮷。"
for (old, new) in [(raw, word), (word, raw)] {
    let original = prefix + old
    let staged = original + new
    let suffix = NSRange(location: prefix.utf16.count, length: old.utf16.count)
    reset(original)
    var ordered = NativeEditor(text)
    var writes = [String]()
    var selected = [NSRange]()
    ordered.onSelection = { span in
        precondition(text.string == staged && span == suffix && writes == [new])
        selected.append(span)
    }
    ordered.onWrite = { value in
        if value.isEmpty {
            precondition(text.string == staged && text.accessibilitySelectedTextRange() == suffix)
        } else {
            precondition(text.string == original && value == new)
        }
        writes.append(value)
        text.setAccessibilitySelectedText(value)
        return true
    }
    precondition(ordered.replace(old, with: new, while: { true }))
    precondition(writes == [new, ""] && selected == [suffix])
    precondition(text.string == prefix + new && NativeEditor(text).atEnd)

    // A setter can acknowledge without writing, delete only the selection,
    // reject the request, or insert a truncated or equally long wrong value.
    for failure in ["ignored", "deleteOnly", "refused", "partial", "wrong"] {
        reset(original)
        var editor = NativeEditor(text)
        var attempts = 0
        editor.onSelection = { _ in fatalError("selected the original before verifying the insertion") }
        editor.onWrite = { value in
            attempts += 1
            precondition(value == new && attempts == 1)
            switch failure {
            case "deleteOnly": text.setAccessibilitySelectedText("")
            case "refused": return false
            case "partial": text.setAccessibilitySelectedText(String(new.dropLast()))
            case "wrong": text.setAccessibilitySelectedText(String(repeating: "x", count: new.utf16.count))
            default: break
            }
            return true
        }
        var ignored = 0
        precondition(!editor.replace(old, with: new, onUnchanged: { ignored += 1 }, while: { true }))
        precondition(ignored == ((failure == "ignored" || failure == "deleteOnly") ? 1 : 0))
        precondition(attempts == 1 && text.string.hasPrefix(original))
        if failure != "partial" && failure != "wrong" { precondition(text.string == original) }
    }

    // Rejection and silent no-op during cleanup leave both segments intact.
    for acknowledged in [false, true] {
        reset(original)
        var editor = NativeEditor(text)
        var deletes = 0
        editor.onWrite = { value in
            if !value.isEmpty { text.setAccessibilitySelectedText(value); return true }
            precondition(text.string == staged && text.accessibilitySelectedTextRange() == suffix)
            deletes += 1
            return acknowledged
        }
        precondition(!editor.replace(old, with: new, while: { true }))
        precondition(deletes == 1 && text.string == staged && NativeEditor(text).atEnd)
    }
}

// A delayed editor may report the old snapshot first. Never repeat the append.
reset(raw)
var delayed = NativeEditor(text)
var waiting = false
var polls = 0
var delivered = 0
delayed.onWrite = { value in
    if value.isEmpty { text.setAccessibilitySelectedText(""); return true }
    delivered += 1
    waiting = true
    return true
}
delayed.beforeRefresh = {
    if waiting {
        polls += 1
        if polls == 2 { waiting = false; text.setAccessibilitySelectedText(word) }
    }
}
precondition(delayed.replace(raw, with: word, while: { true }))
precondition(delivered == 1 && text.string == word && NativeEditor(text).atEnd)

// No range readback, no cleanup. A failed read must not be treated as empty.
reset(raw)
var unreadable = NativeEditor(text)
unreadable.onRead = { _ in text.string == raw }
unreadable.onSelection = { _ in fatalError("cannot verify staged text") }
precondition(!unreadable.replace(raw, with: word, while: { true }))
precondition(text.string == raw + word)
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
precondition(!initial.replace(raw, with: word, while: { false }))
precondition(text.string == raw && NativeEditor(text).atEnd)
precondition(!initial.replace(raw, with: word, while: { text.string == raw }))
precondition(text.string == raw + word)
for duringSelection in [false, true] {
    reset(raw)
    var stale = NativeEditor(text)
    var focused = true
    stale.focus = { focused }
    stale.onWrite = { value in
        precondition(value == word)
        text.setAccessibilitySelectedText(value)
        if !duringSelection { focused = false }
        return true
    }
    stale.afterSelection = { focused = false }
    precondition(!stale.replace(raw, with: word, while: { true }))
    precondition(!focused && text.string == raw + word)
}
// Either side can change while selection is taking effect, even when the
// character count and selection still look exactly right.
for replaced in ["abcdefgh" + word, raw + "新內容"] {
    reset(raw)
    var raced = NativeEditor(text)
    raced.afterSelection = {
        text.string = replaced
        text.setSelectedRange(NSRange(location: 0, length: raw.utf16.count))
    }
    precondition(!raced.replace(raw, with: word, while: { true }))
    precondition(text.string == replaced)
}
reset(word)
let undo = NativeEditor(text)
reset("新內容")
precondition(!undo.replace(word, with: raw, while: { true }))
reset(word + "！")
precondition(!undo.replace(word, with: raw, while: { true }))
precondition(!app.isActive && !window.isVisible)
print("Passed native layout recovery, traditional/simplified undo, secure roles, focus and stale-edit guards")
