import Foundation

nonisolated struct LayoutDetection: Sendable {
    let word: String
    let reading: String
    let missing: String
    let score: Double  // Classifier output, not a calibrated correctness probability.
    var transposed = false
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
    private func classify(_ keys: [UInt8], finalFirstTone: Bool) -> Double {
        var x = [Double](repeating: 0, count: 40)
        var previous = 5
        for key in keys {
            guard let group = key == 32 ? 4 : Self.groupID[key] else { return 0 }
            x[previous * 6 + group] += 1
            previous = group
            if (48...57).contains(key) { x[37] += 1 }
            if "aeiou".utf8.contains(key) { x[38] += 1 }
        }
        // A confirmed first tone closes a syllable just like a tone key.
        // Model that boundary without manufacturing a digit in the payload.
        if finalFirstTone {
            x[previous * 6 + 4] += 1
            previous = 4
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

    // A small conversational vocabulary keeps shell commands, code and
    // arbitrary identifiers out. Never search inside a longer Latin string.
    private static let openers: Set<String> = [
        "ah", "aha", "alright", "amazing", "anyway", "awesome", "bye", "cool", "dear",
        "fine", "good", "great", "ha", "haha", "hello", "hey", "hi", "hmm", "lol",
        "maybe", "no", "nope", "oh", "ok", "okay", "oops", "please", "really",
        "right", "sorry", "sure", "thanks", "thankyou", "well", "wow", "yeah", "yep"
    ]
    // System commands that are also valid first-tone letter sequences.
    private static let commands: Set<String> = ["fm", "nl", "rm", "ul"]

    func detect(_ raw: String) -> LayoutDetection? {
        guard raw.utf8.prefix(37).count <= 36 else { return nil }
        var prefix = ""
        var keys = raw
        if let split = raw.firstIndex(of: " ") {
            let first = raw[..<split]
            if (2...8).contains(first.utf8.count), first.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) {
                let lower = first.lowercased()
                if Self.openers.contains(lower) {
                    guard first == lower || first == lower.uppercased() || first == lower.capitalized else { return nil }
                    prefix = String(raw[...split])
                    keys = String(raw[raw.index(after: split)...])
                } else if Self.commands.contains(lower) || model.vocab[lower] == nil {
                    // Some first-tone syllables are just letters, e.g. ㄕㄨ.
                    // An unrecognized English prefix is never discarded.
                    return nil
                }
            }
        }
        let count = keys.utf8.count
        guard count >= 5, let last = keys.last else { return nil }
        let short = count <= 26 || (count == 27 && "?!.".contains(last))
        guard short || prefix.isEmpty else { return nil }
        // Normalize an all-uppercase token without changing mixed-case identifiers.
        let allUppercase = !keys.utf8.contains { (97...122).contains($0) }
            && keys.utf8.filter { (65...90).contains($0) }.count >= 2
        if allUppercase {
            guard keys.utf8.allSatisfy({ $0 < 128 }), keys.utf8.contains(where: { Self.groupID[$0] == 4 })
            else { return nil }
            keys = keys.lowercased()
        }
        if let single = detectGroup(keys) {
            guard (!allUppercase && prefix.isEmpty) || single.score >= 0.995 else { return nil }
            if prefix.isEmpty { return single }
            return LayoutDetection(word: prefix + single.word, reading: single.reading,
                                   missing: single.missing, score: single.score, transposed: single.transposed)
        }
        guard short else { return nil }
        // A complete sentence on each side makes repeated emphasis distinct
        // from a bare identifier with punctuation or an unfinished question.
        if let gap = keys.firstIndex(where: { $0 == "?" || $0 == "!" }) {
            let mark = keys[gap]
            let marks = keys[gap...].prefix { $0 == mark }
            var tail = keys[marks.endIndex...]
            if tail.first == " " { tail = tail.dropFirst() }
            if !tail.isEmpty {
                guard marks.count <= 3, !tail.contains("?"), !tail.contains("!"),
                      let a = detectGroup(String(keys[..<gap])), a.score >= 0.995,
                      let b = detectGroup(String(tail)), b.score >= 0.985,
                      max(a.score, b.score) >= 0.998,
                      a.missing.isEmpty, b.missing.isEmpty, !a.transposed, !b.transposed,
                      (!allUppercase && prefix.isEmpty) || b.score >= 0.995 else { return nil }
                let separator = String(repeating: mark == "?" ? "？" : "！", count: marks.count)
                return LayoutDetection(word: prefix + a.word + separator + b.word,
                                       reading: a.reading + " " + b.reading,
                                       missing: "", score: min(a.score, b.score))
            }
        }
        // A space immediately after a tone cannot be a first-tone boundary.
        // Only split there, and only if BOTH complete groups independently pass.
        for gap in keys.indices where keys[gap] == " " && gap != keys.startIndex {
            guard "3467".contains(keys[keys.index(before: gap)]) else { continue }
            // A standalone vowel with explicit tone can be a separate
            // interjection. Require a complete phrase between that and a
            // common, explicitly terminated first-tone vowel.
            if prefix.isEmpty, keys[..<gap].utf8.count == 2, keys.last == " " {
                let bytes = Array(keys.utf8)
                guard bytes.count >= 10, !bytes.contains(45),
                      (97...122).contains(bytes[0]), Self.groupID[bytes[0]] == 3,
                      (48...57).contains(bytes[bytes.count - 2]) || (97...122).contains(bytes[bytes.count - 2]),
                      Self.groupID[bytes[bytes.count - 2]] == 3,
                      let first = model.vocab[String(keys.prefix(2))], first.weight >= -5,
                      let last = model.vocab[String(keys.dropLast().suffix(1))], last.weight >= -4.6
                else { return nil }
                let core = Array(bytes.dropFirst(3).dropLast(2))
                guard core.filter({ (97...122).contains($0) }).count >= 2,
                      !core.starts(with: "0x".utf8) else { return nil }
                var pieces = [String]()
                var start = 0
                for (i, key) in core.enumerated() where Self.groupID[key] == 4 {
                    guard i > start else { return nil }
                    pieces.append(String(decoding: core[start...i], as: UTF8.self))
                    start = i + 1
                }
                guard start == core.count, pieces.count >= 2,
                      let phrase = model.vocab[pieces.joined(separator: " ")],
                      phrase.weight >= -4.2 else { return nil }
                let confidence = classify(core, finalFirstTone: false)
                guard confidence >= 0.995 else { return nil }
                let readings = [String(keys.prefix(2))] + pieces + [String(keys.dropLast().suffix(1))]
                let phonetic = readings.map { String($0.utf8.compactMap { Self.phonetic[$0] }) }
                return LayoutDetection(word: first.word + " " + phrase.word + last.word,
                                       reading: phonetic[0] + " " + phonetic.dropFirst().joined(separator: "　"),
                                       missing: "", score: confidence)
            }
            guard let a = detectGroup(String(keys[..<gap])), a.score >= 0.995,
                  let b = detectGroup(String(keys[keys.index(after: gap)...])), b.score >= 0.995,
                  a.missing.isEmpty, b.missing.isEmpty, !a.transposed, !b.transposed else { return nil }
            return LayoutDetection(word: prefix + a.word + " " + b.word, reading: a.reading + " " + b.reading,
                                   missing: "", score: min(a.score, b.score))
        }
        return nil
    }

    /// The caller bounds the entire run, including any terminator, to 36 bytes.
    /// Never lowercase a whole identifier or trim arbitrary punctuation.
    private func detectGroup(_ raw: String) -> LayoutDetection? {
        var bytes = Array(raw.utf8)
        guard bytes.count >= 5 else { return nil }
        let suffix: String
        switch bytes.last {
        case UInt8(ascii: "?"): suffix = "？"
        case UInt8(ascii: "!"): suffix = "！"
        case UInt8(ascii: ".") where Self.groupID[bytes[bytes.count - 2]] == 4 || bytes[bytes.count - 2] == 32:
            suffix = "。"  // In a reading, the same key also spells ㄡ.
        default: suffix = ""
        }
        if !suffix.isEmpty { bytes.removeLast() }
        if (65...90).contains(bytes[0]) { bytes[0] += 32 }  // sentence-initial auto-capitalization
        guard bytes.count >= 5, let last = bytes.last,
              bytes.filter({ (97...122).contains($0) }).count >= 2,
              !bytes.contains(UInt8(ascii: "-")), bytes[0] != UInt8(ascii: "/"), bytes[0] != UInt8(ascii: "."),
              !bytes.starts(with: "0x".utf8) else { return nil }
        // One accidentally repeated initial vowel before a tone is unambiguous
        // only if the rest of the phrase can be read without any repairs.
        let longRun = bytes.count > 26
        let doubled = bytes[0] == bytes[1] && Self.groupID[bytes[0]] == 3
            && (97...122).contains(bytes[0]) && Self.groupID[bytes[2]] == 4
        if doubled { bytes.removeFirst() }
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
        // Some editors leave the last first-tone syllable without the space.
        // Require two explicit boundaries. Only a confirmed reduplication
        // may accompany an earlier inversion if the final space is missing.
        let implicitFinal = start < bytes.count
        if implicitFinal {
            guard syllables.count >= 2, bytes.count - start <= 3 else { return nil }
            // A bare single Latin letter can be the start of a longer reading.
            if bytes.count - start == 1, suffix.isEmpty, (97...122).contains(last) { return nil }
            syllables.append(String(decoding: bytes[start...], as: UTF8.self))
        }
        guard syllables.count >= 2,
              syllables.count < 3 || !syllables.dropFirst().allSatisfy({ $0 == syllables[0] }) else { return nil }
        let score = classify(bytes.filter { $0 != 32 }, finalFirstTone: last == 32 || implicitFinal)

        func detection(_ word: String, _ pieces: [String], missing: String = "",
                       confidence: Double = score, transposed: Bool = false) -> LayoutDetection {
            let phonetic = pieces.map { String($0.utf8.compactMap { Self.phonetic[$0] }) }
            return LayoutDetection(word: word + suffix, reading: phonetic.joined(separator: "　"),
                                   missing: missing, score: confidence, transposed: transposed)
        }

        // Prefer an exact reading. Repair only one malformed syllable, and
        // never alter an explicit tone.
        let malformed = syllables.indices.filter { model.vocab[syllables[$0]] == nil }
        // Beyond the normal repair window, require a full exact phrase
        // parse. No repairs, implicit endings or low-diversity key runs.
        if longRun || syllables.count > 8 {
            guard score >= 0.998, !implicitFinal, !doubled, malformed.isEmpty,
                  syllables.count >= 8, Set(syllables).count >= 5,
                  let path = decode(syllables, singleLimit: 0) else { return nil }
            return detection(path.word, syllables)
        }
        if !implicitFinal, malformed.isEmpty, syllables.count >= 4,
           Self.groupID[bytes[0]] == 3, let intro = model.vocab[syllables[0]], intro.weight >= -5 {
            if score >= 0.998, syllables.count >= 5, Self.groupID[bytes[1]] == 4,
               let tail = decode(Array(syllables.dropFirst()), singleLimit: 0) {
                return detection(intro.word + tail.word, syllables)
            }
            // Dropping an explicit first-tone space after a standalone
            // vowel erases its only boundary. Score both the full sequence
            // with those boundaries and the unmodified phrase after it.
            if bytes[1] == 32, (97...122).contains(bytes[0]),
               bytes.filter({ Self.groupID[$0] == 4 }).count >= 2,
               let tail = decode(Array(syllables.dropFirst())) {
                let confidence = min(classify(bytes, finalFirstTone: false),
                                     classify(Array(bytes.dropFirst(2)), finalFirstTone: false))
                if confidence >= 0.995 {
                    return detection(intro.word + tail.word, syllables, confidence: confidence)
                }
            }
        }
        guard !doubled else { return nil }
        if malformed.isEmpty {
            guard score >= 0.985 else { return nil }
            // Longer sentences can have several single-character words.
            // Require at least four characters covered by multi-character entries
            // before allowing more than one standalone character.
            let limit = score >= 0.995 ? max(1, min(3, syllables.count - 4)) : 1
            if let best = decode(syllables, singleLimit: limit)
                ?? (score >= 0.998 && !implicitFinal ? decode(syllables, bridge: true) : nil) {
                return detection(best.word, syllables)
            }

            // An omitted ㄧ/ㄨ/ㄩ can leave a valid but unrelated syllable.
            // Only try this after exact decoding failed. Require four explicit
            // tones, four phrase-backed characters and one unique repair.
            guard score >= 0.998, !implicitFinal, bytes.filter({ Self.groupID[$0] == 4 }).count >= 4
            else { return nil }
            var repair: LayoutDetection?
            for (index, syllable) in syllables.enumerated() {
                let keys = Array(syllable.utf8)
                guard keys.count == 3, let onset = Self.groupID[keys[0]], onset < 2,
                      Self.groupID[keys[1]] == 3, Self.groupID[keys[2]] == 4 else { continue }
                for medial in Self.groups[2] {
                    var pieces = syllables
                    pieces[index].insert(medial, at: syllable.index(after: syllable.startIndex))
                    guard model.vocab[pieces[index]] != nil,
                          let path = decode(pieces, singleLimit: min(1, pieces.count - 4),
                                            bridge: true, phraseAt: index) else { continue }
                    guard repair == nil else { return nil }
                    repair = detection(path.word, pieces, missing: String(medial))
                }
            }
            return repair
        }
        // Repair is intentionally stricter. Short codes like j3b94 can also
        // have a high layout score after inserting a speculative tone.
        guard bytes.count >= 7, malformed.count == 1, let index = malformed.first else { return nil }
        if implicitFinal {
            let pair = syllables.suffix(2)
            guard index < syllables.count - 2, pair.first == pair.last,
                  model.vocab[pair.joined(separator: " ")] != nil else { return nil }
        }
        let fused = syllables[index]
        var result: LayoutDetection?
        var best = -Double.infinity
        var runnerUp = -Double.infinity
        func consider(_ path: Path, _ pieces: [String], tone: String = "", swapScore: Double? = nil) {
            if path.weight > best {
                if path.word != result?.word { runnerUp = best }
                best = path.weight
                result = detection(path.word, pieces, missing: tone,
                                   confidence: swapScore ?? score, transposed: swapScore != nil)
            } else if path.word != result?.word {
                runnerUp = max(runnerUp, path.weight)
            }
        }
        // A single adjacent inversion may put a medial before the initial,
        // or the final before a medial. Require four phrase-backed characters
        // including the correction. Do not guess a standalone character.
        if syllables.count >= 4, bytes.filter({ Self.groupID[$0] == 4 }).count >= 2 {
            let letters = Array(fused.utf8)
            for i in 1..<letters.count {
                guard let a = Self.groupID[letters[i-1]], let b = Self.groupID[letters[i]],
                      a < 4, a > b else { continue }
                var swapped = letters
                swapped.swapAt(i-1, i)
                var pieces = syllables
                pieces[index] = String(decoding: swapped, as: UTF8.self)
                guard model.vocab[pieces[index]] != nil,
                      let path = decode(pieces, singleLimit: min(1, pieces.count - 4), bridge: true,
                                        phraseAt: index) else { continue }
                // An inversion can score very poorly precisely because it
                // violates syllable order. Score the validated correction,
                // preserving internal first-tone boundaries as transitions.
                var corrected = [UInt8]()
                for piece in pieces {
                    if let previous = corrected.last, Self.groupID[previous] != 4 { corrected.append(32) }
                    corrected.append(contentsOf: piece.utf8)
                }
                let confidence = classify(corrected, finalFirstTone: last == 32 || implicitFinal)
                guard confidence >= 0.998 else { continue }
                consider(path, pieces, swapScore: confidence)
            }
        }
        guard !implicitFinal, score >= 0.995 else { return best - runnerUp >= 0.35 ? result : nil }
        for cut in 1...min(3, fused.count) {
            let tail = String(fused.dropFirst(cut))
            guard model.vocab[tail] != nil else { continue }
            for tone in ["", "3", "4", "6", "7"] {
                let head = String(fused.prefix(cut)) + tone
                guard model.vocab[head] != nil else { continue }
                var pieces = syllables
                pieces.replaceSubrange(index...index, with: [head, tail])
                guard let path = decode(pieces) else { continue }
                consider(path, pieces, tone: tone)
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

    // Viterbi search over public phrase scores. Keep standalone characters
    // sparse and frequent. At least one multi-character entry is required.
    private func decode(_ readings: [String], singleLimit: Int = 1,
                        bridge: Bool = false, phraseAt: Int? = nil) -> Path? {
        var paths = Array<Path?>(repeating: nil, count: readings.count + 1)
        paths[0] = Path()
        for end in 1...readings.count {
            for start in max(0, end - 6)..<end {
                guard var path = paths[start],
                      let entry = model.vocab[readings[start..<end].joined(separator: " ")] else { continue }
                if end == start + 1 {
                    // One less frequent character between two complete phrases.
                    let middle = bridge && start >= 2 && readings.count - end >= 2
                    guard start != phraseAt, path.singles < singleLimit,
                          entry.weight >= (middle ? -5.1 : -4.6) else { continue }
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
