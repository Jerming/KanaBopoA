import Foundation

@main
enum CompositionTests {
    static func main() {
        let owner = NSObject(), other = NSObject()
        func anchor(_ client: NSObject, _ revision: UInt64, _ start: Int, _ length: Int) -> CompositionAnchor? {
            CompositionAnchor(revision: revision, owner: client,
                              range: NSRange(location: start, length: length), text: "𠮷野")
        }
        let current = anchor(owner, 4, 2, 3)
        precondition(current != nil && current == anchor(owner, 4, 2, 3))
        precondition(current != anchor(owner, 4, 3, 3) && current != anchor(other, 4, 2, 3))
        precondition(current != anchor(owner, 5, 2, 3) && anchor(owner, 4, NSNotFound, 3) == nil)
        precondition(anchor(owner, 4, 2, 2) == nil)

        let session = AdviceSession()
        let suggestion = LocalAdvisor.checkedSuggestion(in: "𠮷野", original: "𠮷野", replacement: "吉野")!
        let fix = PendingCorrection(suggestion: suggestion, anchor: current!)
        precondition(fix.applying(to: "𠮷野", at: current) == "吉野")
        for stale in [anchor(other, 4, 2, 3), anchor(owner, 5, 2, 3), anchor(owner, 4, 3, 3), nil] {
            precondition(fix.applying(to: "𠮷野", at: stale) == nil)
        }
        precondition(fix.applying(to: "𠮷田", at: current) == nil)
        session.correction = fix
        session.priorRanking = "原文"
        let revision = session.generation
        session.invalidate()
        precondition(session.correction == nil && session.priorRanking == nil && session.generation != revision)
        session.remember("測試")
        session.remember("su3cl3a87")
        precondition(session.context.isEmpty)
        session.remember("測試")
        session.invalidate(clearContext: true)
        precondition(session.context.isEmpty)
        print("PASS scoped Zhuyin advice, cancellation and composition ownership")
    }
}
