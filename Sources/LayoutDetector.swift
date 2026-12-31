import Foundation

nonisolated struct LayoutDetection: Sendable {
    let word: String
    let reading: String
    let missing: String
    let score: Double  // Classifier output, not a calibrated correctness probability.
}

/// A stateless classifier for one complete ASCII token typed with the standard
/// Taiwan keyboard. Never scan for substrings: a valid token inside a URL,
/// identifier or shell command must not be salvaged from its surroundings.
nonisolated struct LayoutDetector: Sendable {
    private struct Entry: Decodable, Sendable {
        let word: String
        let weight: Double

        init(from decoder: Decoder) throws {
            var fields = try decoder.unkeyedContainer()
            word = try fields.decode(String.self)
            weight = try fields.decode(Double.self)
        }
    }

    private struct Model: Decodable, Sendable {
        let version: Int
        let nn: [[Double]]
        let vocab: [String: Entry]
    }

    private let model: Model

    /// Prepare once on a worker queue. Inference does no disk I/O or IPC.
    static func bundled() throws -> LayoutDetector {
        let model = try JSONDecoder().decode(Model.self, from: Data(LayoutWeights.json.utf8))
        guard model.version == 1, model.nn.map(\.count) == [640, 16, 16, 1],
              !model.vocab.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return LayoutDetector(model: model)
    }

    private static let groups = ["1qaz2wsxedcrfv", "5tgbyhn", "ujm", "8ik,9ol.0p;/-", "3467"]
    private static let groupID: [UInt8: Int] = {
        var table = [UInt8: Int]()
        for (i, group) in groups.enumerated() {
            for key in group.utf8 { table[key] = i }
        }
        return table
    }()
    private static let phonetic = Dictionary(uniqueKeysWithValues: zip(
        groups.joined().utf8, "ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦˇˋˊ˙"
    ))

    // 36 adjacent key-group counts, including word boundaries, plus length,
    // digit share, vowel share and final tone. Same feature order as train.py.
    private func classify(_ keys: [UInt8]) -> Double {
        var x = [Double](repeating: 0, count: 40)
        var previous = 5
        for key in keys {
            guard let group = Self.groupID[key] else { return 0 }
            x[previous * 6 + group] += 1
            previous = group
            if (48...57).contains(key) { x[37] += 1 }
            if "aeiou".utf8.contains(key) { x[38] += 1 }
        }
        x[previous * 6 + 5] += 1
        x[36] = min(Double(keys.count) / 10, 2)
        x[37] /= Double(keys.count)
        x[38] /= Double(keys.count)
        x[39] = previous == 4 ? 1 : 0

        let weights = model.nn
        var logit = weights[3][0]
        for unit in 0..<16 {
            var h = weights[1][unit]
            for j in x.indices where x[j] != 0 { h += x[j] * weights[0][j * 16 + unit] }
            logit += max(0, h) * weights[2][unit]
        }
        return 1 / (1 + exp(-logit))
    }

    /// Accept a short, complete reading with at least two tone boundaries.
    /// 3/4/6/7 are tone keys. Space is explicit first tone between syllables.
    func detect(_ raw: String) -> LayoutDetection? {
        let bytes = Array(raw.utf8.prefix(27))
        guard (5...26).contains(bytes.count), let last = bytes.last, Self.groupID[last] == 4,
              bytes.filter({ (97...122).contains($0) }).count >= 2,
              !raw.contains("-"), !raw.hasPrefix("/"), !raw.hasPrefix("."),
              !raw.hasPrefix("0x") else { return nil }
        var syllables = [String]()
        var start = 0
        for (i, key) in bytes.enumerated() {
            let space = key == 32
            guard space || Self.groupID[key] != nil else { return nil }
            // Conservatively skip domain names and path components.
            if key == 46 || key == 47 {
                guard i + 1 < bytes.count, Self.groupID[bytes[i + 1]] == 4 || bytes[i + 1] == 32 else {
                    return nil
                }
            }
            guard space || Self.groupID[key] == 4 else { continue }
            guard (1...6).contains(i - start) else { return nil }
            syllables.append(String(decoding: bytes[start..<(space ? i : i + 1)], as: UTF8.self))
            start = i + 1
        }
        guard (2...8).contains(syllables.count),
              syllables.count < 3 || !syllables.dropFirst().allSatisfy({ $0 == syllables[0] }) else { return nil }
        let score = classify(bytes.filter { $0 != 32 })
        guard score >= 0.985 else { return nil }

        func detection(_ word: String, _ pieces: [String], missing: String = "") -> LayoutDetection {
            let phonetic = pieces.map { String($0.utf8.compactMap { Self.phonetic[$0] }) }
            return LayoutDetection(word: word, reading: phonetic.joined(separator: "　"), missing: missing, score: score)
        }

        // Prefer an exact reading. Recover at most one missing boundary, and
        // only inside a malformed syllable. Never alter an explicit tone.
        let malformed = syllables.indices.filter { model.vocab[syllables[$0]] == nil }
        if malformed.isEmpty {
            guard let best = decode(syllables) else { return nil }
            return detection(best.word, syllables)
        }
        // Repair is intentionally stricter. Short codes like j3b94 can also
        // have a high layout score after inserting a speculative tone.
        guard bytes.count >= 7, malformed.count == 1, let index = malformed.first,
              score >= 0.995 else { return nil }
        let fused = syllables[index]
        var result: LayoutDetection?
        var best = -Double.infinity
        var runnerUp = -Double.infinity
        for cut in 1...min(3, fused.count) {
            let tail = String(fused.dropFirst(cut))
            guard model.vocab[tail] != nil else { continue }
            for tone in ["", "3", "4", "6", "7"] {
                let head = String(fused.prefix(cut)) + tone
                guard model.vocab[head] != nil else { continue }
                var pieces = syllables
                pieces.replaceSubrange(index...index, with: [head, tail])
                guard let path = decode(pieces) else { continue }
                if path.weight > best {
                    if path.word != result?.word { runnerUp = best }
                    best = path.weight
                    result = detection(path.word, pieces, missing: tone)
                } else if path.word != result?.word {
                    runnerUp = max(runnerUp, path.weight)
                }
            }
        }
        // Similar scores for competing repairs are not a reliable signal.
        return best - runnerUp >= 0.35 ? result : nil
    }

    private struct Path {
        var word = ""
        var weight = 0.0
        var singles = 0
    }

    // Viterbi search over the public phrase scores. Require a known phrase
    // and at most one frequent standalone character in the entire token.
    private func decode(_ readings: [String]) -> Path? {
        var paths = Array<Path?>(repeating: nil, count: readings.count + 1)
        paths[0] = Path()
        for end in 1...readings.count {
            for start in max(0, end - 6)..<end {
                guard var path = paths[start],
                      let entry = model.vocab[readings[start..<end].joined(separator: " ")] else { continue }
                if end == start + 1 {
                    guard path.singles == 0, entry.weight >= -4.6 else { continue }
                    path.singles += 1
                }
                path.weight += entry.weight
                if let previous = paths[end], previous.weight >= path.weight { continue }
                path.word += entry.word
                paths[end] = path
            }
        }
        return paths[readings.count]
    }
}
