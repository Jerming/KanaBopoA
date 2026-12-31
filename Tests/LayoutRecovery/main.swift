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
for unsafe in ["@", ":", "/", "-", "_", ".", "a", "4", "#"] {
    precondition(!InsertionRun.boundary(unsafe))
}
let detector = try LayoutDetector.bundled()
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
precondition(!run.eligible && run.range.length == 27)

func reset(_ content: String) {
    text.string = content
    text.setSelectedRange(NSRange(location: content.utf16.count, length: 0))
}
for prefix in ["", "前綴！", "𠮷 👩🏽‍💻 中\n"] {
    for output in [word, simplified!] {
        reset(prefix)
        run.reset(text.accessibilityNumberOfCharacters())
        for (i, char) in raw.enumerated() {
            text.insertText(String(char), replacementRange: NSRange(location: NSNotFound, length: 0))
            run.observe(text.accessibilityNumberOfCharacters(), now: Double(i) * 0.1)
        }
        let boundary = run.start == 0 || InsertionRun.boundary(
            text.accessibilityString(for: NSRange(location: run.start - 1, length: 1)) ?? "")
        precondition(run.eligible && boundary)
        let editor = NativeEditor(text)
        precondition(InsertionRun.token(editor.text(run.range)!, afterBoundary: boundary) == raw)
        precondition(editor.replace(raw, with: output, while: { true }))
        let modified = NativeEditor(text)
        precondition(text.string == prefix + output && modified.atEnd)
        precondition(modified.replace(output, with: raw, while: { true }))
        precondition(text.string == prefix + raw && NativeEditor(text).atEnd)
    }
}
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
