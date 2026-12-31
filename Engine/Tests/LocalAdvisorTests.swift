import Foundation
import FoundationModels

private actor ModelProbe {
    private(set) var prompts: [String] = []
    func record(_ request: LocalAdvisor.Request) { prompts.append(request.prompt) }
}

@main
enum LocalAdvisorTests {
    static func request(_ candidates: [String], context: String = "", current: String? = nil,
                        highlight: Bool = true, simplified: Bool = false) -> LocalAdvisor.Request? {
        LocalAdvisor.Request(context: context, current: current ?? candidates.first ?? "",
                             candidates: candidates, highlight: highlight, simplified: simplified)
    }

    static func main() async throws {
        let choices = request(["我想呵水", "我想喝水"], context: "運動結束")!
        precondition(choices.prompt == "前文 \"運動結束\"\n候選\nA: \"我想呵水\"\nB: \"我想喝水\"")
        precondition(choices.labels == ["A", "B"] && choices.proofread)
        precondition(request(["我想喝水", "我想呵水"], current: "我想呵水") == nil)
        precondition(request([], current: "兩字") == nil)
        precondition(request([], current: "這是手選詞", highlight: false) == nil)
        precondition(request(["今天下雨"], context: String(repeating: "雨", count: 65)) == nil)
        let long = String(repeating: "𠮷", count: 65)
        for candidates in [[], ["一"], ["一", "一"], ["中文", " "], ["字", "句\n"], ["字", long],
                           ["nihongo", "日本語"], ["天氣", "てんき"], ["注音", "ㄅㄆㄇ"],
                           (0...16).map { String(UnicodeScalar(0x4e00 + $0)!) }] {
            precondition(request(candidates) == nil)
        }
        for context in [long, "hello", "今日は", "中文!"] {
            precondition(request(["權限", "全線"], context: context) == nil)
        }

        func check(_ text: String, _ word: String, _ fix: String, simplified: Bool = false) -> LocalAdvisor.Suggestion? {
            LocalAdvisor.checkedSuggestion(in: text, original: word, replacement: fix, simplified: simplified)
        }
        // A Han grapheme can contain non-Han scalars. Enforce the same boundary
        // for context, candidates and corrections, including supplementary Han.
        precondition(LocalAdvisor.isHan("國人𠮷"))
        for scalar in ["\u{200D}", "\u{200C}", "\u{FE0F}", "\u{FEFF}", "\u{2060}", "\u{0301}",
                       "\u{E0100}", "a", "3", "あ", "ㄅ", " "] {
            for text in [scalar + "國人", "國" + scalar + "人", "國人" + scalar] {
                precondition(!LocalAdvisor.isHan(text))
                precondition(request(["國人", "過人"], context: text) == nil)
                precondition(request(["過人", text]) == nil)
                precondition(check(text, "國", "過") == nil)
            }
        }
        precondition(check("今天天汽真好", "天汽", "天气")?.replacement == "天氣")
        precondition(check("今天天汽真好", "天汽", "天氣", simplified: true)?.replacement == "天气")
        precondition(check("今天天气真好", "天气", "天氣", simplified: true) == nil)
        let sample = "𠮷野的天汽好"
        let edit = check(sample, "天汽", "天氣")!
        precondition(edit.range == NSRange(location: 4, length: 2))
        precondition((sample as NSString).substring(with: edit.range) == edit.original)
        precondition(edit.applying(to: sample) == "𠮷野的天氣好")
        precondition(edit.applying(to: "𠮷野的天汽差") == nil)
        precondition(edit.applying(to: "𠮷野的天汽好天汽") == nil)
        precondition(check("天汽好", "天汽", "天氣", simplified: true)?.applying(to: "天汽好") == "天气好")
        precondition(check("見到你很心開", "心開", "開心")?.applying(to: "見到你很心開") == "見到你很開心")
        for (text, word, fix) in [
            ("今天天汽很好", "天汽", "天氣"), ("𠮷野家", "𠮷野", "吉野"),
            ("見到你很心開", "心開", "開心")
        ] {
            let result = check(text, word, fix)
            precondition(result?.original == word && result?.replacement == fix)
        }
        for (text, word, fix) in [
            ("今天天氣很好", "", "天氣"), ("你好", "你好", ""), ("你好", "伱好", "你好"),
            ("你好", "你好", "你好"), ("向前向前", "向前", "往前"), ("天天天", "天天", "天夭"),
            ("天氣很好", "天氣", "天气"), ("今天天氣很好", "今天天氣很好", "今天天氣好"),
            ("天氣", "天氣", "宇宙"), ("今天天汽", "天汽", "天氣！"), ("天空", "天空", "天\u{200d}空"),
            ("recieved", "recieved", "received"), ("開新です", "開新", "開心"),
            ("漢字", "漢字", "かんじ"), ("hello開新", "開新", "開心"), (long, long, "長")
        ] {
            precondition(check(text, word, fix) == nil)
        }

        // Use the actual response schema and decoder without requiring Apple Intelligence.
        func run(_ input: LocalAdvisor.Request, _ reply: GeneratedContent?) async throws -> LocalAdvisor.Decision? {
            _ = try input.schema()
            let probe = ModelProbe()
            let decision = await LocalAdvisor.advise(input) { snapshot in
                await probe.record(snapshot)
                return reply
            }
            let prompts = await probe.prompts
            precondition(prompts == [input.prompt])
            return decision
        }
        func response(_ label: String, _ original: String = "", _ replacement: String = "") -> GeneratedContent {
            GeneratedContent(properties: ["choice": label, "original": original, "replacement": replacement])
        }
        let both = request(["我想買一杯茶", "我想喝一杯荼"], context: "口渴了")!
        let decision = try await run(both, response("B", "杯荼", "杯茶"))!
        precondition(decision.selection == "我想喝一杯荼")
        precondition(decision.correction?.applying(to: decision.selection) == "我想喝一杯茶")
        precondition(decision.correction?.applying(to: both.candidates[0]) == nil)
        for wrongSpan in [response("B", "想買", "想賣"), response("B", "口渴", "口喝")] {
            let result = try await run(both, wrongSpan)
            precondition(result?.selection == both.candidates[1] && result?.correction == nil)
        }
        let contradictory = try await run(choices, response("B", "喝水", "呵水"))
        precondition(contradictory == nil)
        let single = request([], context: "明天", current: "天汽會轉好", simplified: true)!
        precondition(single.labels == ["A"] && single.candidates == ["天汽會轉好"])
        let corrected = try await run(single, response("A", "天汽", "天氣"))
        precondition(corrected?.correction?.replacement == "天气")
        for rankOnly in [request(["空中", "空鐘"])!, request(both.candidates, highlight: false)!] {
            precondition(!rankOnly.proofread)
            let chosen = try await run(rankOnly, response("B", "杯荼", "杯茶"))
            precondition(chosen?.selection == rankOnly.candidates[1] && chosen?.correction == nil)
        }
        for invalid in [nil, response("Z"), GeneratedContent("A")] {
            let empty = try await run(both, invalid)
            precondition(empty == nil)
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let result = await LocalAdvisor.advise(choices) { _ in fatalError("cancelled request dispatched") }
            precondition(result == nil)
        }
        await cancelled.value
        let late = Task {
            let result = await LocalAdvisor.advise(choices) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return GeneratedContent(properties: ["choice": "B"])
            }
            precondition(result == nil)
        }
        await late.value
        print("LocalAdvisor passed single-call ranking and correction, Unicode, invalid replies and cancellation")
    }
}
