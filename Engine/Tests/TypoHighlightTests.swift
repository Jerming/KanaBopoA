import AppKit

@main
enum TypoHighlightTests {
    // Use only the process's volatile domain. Never open the IME's preferences.
    static func main() {
        let defaults = UserDefaults(suiteName: "test.xiaogu.TypoHighlight." + UUID().uuidString)!
        func render(_ source: NSAttributedString, cursor: UInt? = nil,
                    tooltip: String = "", secure: Bool = false) -> (marked: NSAttributedString, tooltip: String) {
            TypoHighlight.presentation(for: source, cursorIndex: cursor ?? UInt(source.length),
                                       tooltip: tooltip, defaults: defaults, secureInput: { secure })
        }
        func source(_ text: String) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [
                .markedClauseSegment: 0, .underlineStyle: NSUnderlineStyle.single.rawValue
            ])
        }
        func marks(_ result: NSAttributedString) -> [Int] {
            (0..<result.length).filter { index in
                let attrs = result.attributes(at: index, effectiveRange: nil)
                precondition(attrs[.markedClauseSegment] as? Int == 0)
                let marked = attrs[.backgroundColor] != nil
                precondition((attrs[.underlineColor] != nil) == marked)
                let style: NSUnderlineStyle = marked ? .thick : .single
                precondition(attrs[.underlineStyle] as? Int == style.rawValue)
                return marked
            }
        }
        // Prefix contains a surrogate pair and a combining sequence.
        let prefix = "🚲e\u{301}我"
        precondition(TypoHighlight.rules.count == 116)
        for rule in TypoHighlight.rules.values {
            let input = source(prefix + rule.found)
            let result = render(input)
            let found = Array(rule.found.utf16), fix = Array(rule.fix.utf16)
            let differences = found.indices.filter { found[$0] != fix[$0] }
            precondition(differences.count == 1)
            precondition(marks(result.marked) == [prefix.utf16.count + differences[0]])
            precondition(result.marked.string.utf16.elementsEqual(input.string.utf16))
            precondition(marks(input).isEmpty)
            precondition(result.tooltip == "建議「\(rule.fix)」")
            let corrected = source(rule.fix)
            precondition(render(corrected).marked === corrected)
            precondition(render(corrected).tooltip.isEmpty)
        }

        let sentence = source("迫不急待按步就班、再接再勵不知所錯")
        let result = render(sentence)
        precondition(marks(result.marked) == [2, 5, 12, 16])
        precondition(result.tooltip == "建議「不知所措」")
        precondition(render(sentence, cursor: 2).tooltip == "建議「迫不及待」")
        precondition(render(sentence, cursor: 6).tooltip == "建議「按部就班」")
        precondition(render(source("再接再励")).tooltip == "建議「再接再厉」")
        precondition(render(source("不知所错")).tooltip == "建議「不知所措」")
        precondition(render(sentence, tooltip: "existing").tooltip == "existing")
        precondition(render(source("迫不急待，")).tooltip.isEmpty)
        for text in ["", "迫不急", "迫不急ㄉㄞˋ", "按步，就班", "權力、權利、全力", "再接再厲"] {
            let input = source(text)
            precondition(render(input).marked === input && render(input).tooltip.isEmpty)
        }
        let secure = render(sentence, secure: true)
        precondition(secure.marked === sentence && secure.tooltip.isEmpty)
        defaults.setVolatileDomain(["HighlightTypos": false], forName: UserDefaults.argumentDomain)
        let disabled = render(sentence)
        precondition(disabled.marked === sentence && disabled.tooltip.isEmpty)
        precondition(render(sentence, tooltip: "existing").tooltip == "existing")
        defaults.setVolatileDomain(["HighlightTypos": true], forName: UserDefaults.argumentDomain)
        precondition(marks(render(sentence).marked) == [2, 5, 12, 16])
        print("TypoHighlight: 116 exact rules, UTF-16, native hints, secure input and opt-out passed")
    }
}
