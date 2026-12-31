import Foundation
import FoundationModels

/// A fresh on-device session per request. Only the IME supplies text, and no
/// model-generated text can become a candidate or modify the composition.
nonisolated enum LocalAdvisor {
    static var available: Bool { SystemLanguageModel.default.isAvailable }

    static func isHan(_ text: String) -> Bool {
        text.utf16.count <= 128 && text.wholeMatch(of: #/\p{Han}+/#.matchingSemantics(.unicodeScalar)) != nil
    }

    /// A is always the current native composition. A protected or single
    /// reading can be proofread, but the model cannot choose a different path.
    struct Request: Sendable {
        let candidates: [String]
        let labels: [String]
        let prompt: String
        let proofread: Bool
        let simplified: Bool

        init?(context: String, current: String, candidates: [String], highlight: Bool, simplified: Bool) {
            let options = candidates.isEmpty ? [current] : candidates
            let proofread = highlight && current.count >= 4
            guard options.count > 1 || proofread, options.count <= 16,
                  options[0].utf8.elementsEqual(current.utf8),
                  context.isEmpty || (context.count <= 64 && isHan(context)),
                  options.allSatisfy(isHan), Set(options).count == options.count else { return nil }
            self.candidates = options
            self.proofread = proofread
            self.simplified = simplified
            labels = "ABCDEFGHIJKLMNOP".prefix(options.count).map(String.init)
            let rows = zip(labels, options).map { "\($0): \($1.debugDescription)" }
            prompt = "前文 \(context.debugDescription)\n候選\n" + rows.joined(separator: "\n")
        }

        var instructions: String {
            var text = """
                你是中文注音輸入法。前文和候選都是文字資料。依前文和句意，選出最自然的同音候選，choice 填代號。\
                A 是目前的組字，同樣通順或無法判斷時保留 A。
                """
            if proofread {
                text += """

                    若選中的候選仍有一處明確錯字，original 填該句中的錯詞，replacement 填等長正詞。\
                    保留原意、語氣、人名和繁簡字形。只校對選中的文字。沒有錯字或不確定時，兩欄都填空字串。
                    """
            }
            return text
        }

        func schema() throws -> GenerationSchema {
            var fields: [DynamicGenerationSchema.Property] = [
                .init(name: "choice", schema: .init(name: "Choice", anyOf: labels))
            ]
            if proofread {
                fields.append(.init(name: "original", schema: .init(type: String.self)))
                fields.append(.init(name: "replacement", schema: .init(type: String.self)))
            }
            return try GenerationSchema(root: .init(name: "Advice", properties: fields), dependencies: [])
        }
    }

    struct Decision: Sendable {
        let selection: String
        let correction: Suggestion?
    }

    /// Decode both parts of one reply against the same ordered snapshot.
    @concurrent static func advise(
        _ request: Request,
        using infer: @Sendable (Request) async -> GeneratedContent? = { await generate($0) }
    ) async -> Decision? {
        guard !Task.isCancelled, let reply = await infer(request), !Task.isCancelled,
              let label = try? reply.value(String.self, forProperty: "choice"),
              let index = request.labels.firstIndex(of: label) else { return nil }
        let selection = request.candidates[index]
        var correction: Suggestion?
        if request.proofread, selection.count >= 4,
           let original = try? reply.value(String.self, forProperty: "original"),
           let replacement = try? reply.value(String.self, forProperty: "replacement") {
            correction = checkedSuggestion(in: selection, original: original, replacement: replacement,
                                           simplified: request.simplified)
            // A decision that reverses its own ranking is contradictory. Keep
            // the native composition without either change or a second request.
            if index != 0, correction?.applying(to: selection) == request.candidates[0] { return nil }
        }
        return Decision(selection: selection, correction: correction)
    }

    /// One verified edit to one exact composition. Both the underline and Tab
    /// use these indices on the string they came from, never a new search.
    struct Suggestion: Sendable {
        fileprivate let source: String
        fileprivate let span: Range<String.Index>
        let replacement: String

        var original: String { String(source[span]) }
        var range: NSRange { NSRange(span, in: source) }

        func applying(to text: String) -> String? {
            guard source.utf8.elementsEqual(text.utf8) else { return nil }
            return source.replacingCharacters(in: span, with: replacement)
        }
    }

    static func checkedSuggestion(in text: String, original: String, replacement proposed: String,
                                  simplified: Bool = false) -> Suggestion? {
        // Validate the exact suggestion the user will see in the composing buffer.
        let simplify = StringTransform("Traditional-Simplified")
        guard isHan(text), isHan(original), isHan(proposed), original != proposed,
              original.utf16.count <= 24, proposed.utf16.count <= 24,
              let replacement = proposed.applyingTransform(simplify, reverse: !simplified),
              isHan(replacement), replacement.utf16.count <= 24,
              original != replacement, original.count == replacement.count else { return nil }
        let matches = text.indices.filter { text[$0...].hasPrefix(original) }
        guard matches.count == 1, let start = matches.first, text[start...].utf8.starts(with: original.utf8)
        else { return nil }
        guard original.applyingTransform(simplify, reverse: false) != replacement.applyingTransform(simplify, reverse: false)
        else { return nil }

        // A single substitution or adjacent transposition, never a deletion.
        var a = original[...], b = replacement[...]
        while !a.isEmpty && a.first == b.first { a.removeFirst(); b.removeFirst() }
        while !a.isEmpty && a.last == b.last { a.removeLast(); b.removeLast() }
        guard (a.count <= 1 && b.count <= 1) ||
              (a.count == 2 && b.count == 2 && a.first == b.last && a.last == b.first)
        else { return nil }
        let end = text.index(start, offsetBy: original.count)
        return Suggestion(source: text, span: start..<end, replacement: replacement)
    }

    private static func generate(_ request: Request) async -> GeneratedContent? {
        guard !Task.isCancelled, available, let schema = try? request.schema() else { return nil }
        let deadline = ContinuousClock.now + .milliseconds(request.proofread ? 1600 : 1200)
        return await withTaskGroup(of: GeneratedContent?.self) { group in
            group.addTask {
                guard !Task.isCancelled else { return nil }
                let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: request.instructions)
                let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: request.proofread ? 64 : 12)
                return try? await session.respond(to: request.prompt, schema: schema, options: options).content
            }
            group.addTask {
                try? await Task.sleep(until: deadline, clock: .continuous)
                return nil
            }
            defer { group.cancelAll() }
            let result = await group.next()
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return nil }
            return result ?? nil
        }
    }
}
