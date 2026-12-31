import Foundation

/// An intentionally narrow recognizer for a complete token typed in an
/// English layout. Source, secure-input and token-boundary checks belong to
/// the caller. This component has no access to the document or input source.
nonisolated enum RomajiDetector {
    static func detect(_ raw: String) -> String? {
        var input = Array(raw.utf8.prefix(28))
        guard (5...27).contains(input.count) else { return nil }
        var suffix = ""
        while let last = input.last, last == 33 || last == 63 {
            guard suffix.count < 2 else { return nil }
            suffix = (last == 33 ? "！" : "？") + suffix
            input.removeLast()
        }
        guard (5...26).contains(input.count) else { return nil }
        // A Caps Lock run must consist entirely of capitals. Mixed-case
        // identifiers stay untouched, as do abbreviations outside the grammar.
        if input.allSatisfy({ (65...90).contains($0) }) {
            for i in input.indices { input[i] += 32 }
        } else if (65...90).contains(input[0]) {
            input[0] += 32 // sentence auto-capitalization
        }
        guard input.allSatisfy({ (97...122).contains($0) }),
              let kana = parse(input) else { return nil }
        // Common phonetic spellings of the greeting particle.
        switch kana {
        case "こんにちわ": return "こんにちは" + suffix
        case "こんばんわ": return "こんばんは" + suffix
        default:
            guard accepted.contains(kana) || (input.count >= 8 && hasSentenceEnding(kana)) else { return nil }
            return kana + suffix
        }
    }

    // Productive sentence endings also work with unseen stems. Short or
    // ambiguous endings such as です, ます, たい and ね alone are insufficient.
    private static let endings = [
        "おねがいします", "になります", "ませんでした", "ませんか", "しました",
        "ください", "すぎます", "たいです", "ましょう", "ですか", "でした"
    ]

    private static func hasSentenceEnding(_ kana: String) -> Bool {
        guard kana.count >= 5, !kana.hasPrefix("ん"), !kana.hasPrefix("っ"),
              !kana.contains("んん"), !kana.contains("っっ"),
              let ending = endings.first(where: { kana.hasSuffix($0) }) else { return false }
        let stem = kana.dropLast(ending.count)
        guard stem.count >= 2, !stem.hasSuffix("っ"), Set(stem).count >= 2 else { return false }
        return true
    }

    // A valid kana parse by itself is weak evidence: English words, names,
    // and established loanwords often parse perfectly. Require a complete
    // expression or a known stem with a matching polite inflection.
    private static let accepted: Set<String> = {
        var phrases: Set<String> = [
            "あいうえお", "こんにちは", "こんばんは", "にほんご", "おはよう", "おやすみ",
            "おやすみなさい", "おひさしぶり", "はじめまして", "すみません", "すいません",
            "ごめんなさい", "どういたしまして", "こちらこそ", "おめでとう", "おつかれさま",
            "おかえりなさい", "ただいま", "いってきます", "いってらっしゃい", "いただきます",
            "ごちそうさま", "ようこそ", "いらっしゃいませ", "よろしく", "もしもし", "おげんきで",
            "じゃあね", "じゃあまた", "それでは", "またあした", "さようなら", "さよなら",
            "がっこう", "きょうは", "おきゃくさま", "わかった", "よかった",
            "だいじょうぶ", "がんばって", "おだいじに", "しゅっちょう", "いっしょに"
        ]
        func combine(_ stems: [String], _ endings: [String]) {
            for stem in stems {
                for ending in endings { phrases.insert(stem + ending) }
            }
        }
        combine(["ありがと", "ありがとう", "どうもありがとう"], ["", "ございます", "ございました"])
        combine(["おはよう", "おめでとう"], ["ございます"])
        combine(["おねがい", "よろしくおねがい", "しつれい"], ["します", "いたします"])
        combine(["いき", "かえり", "わかり", "おねがいし", "たべ", "のみ", "がんばり", "し"],
                ["ます", "ますか", "ましょう", "ました", "ましたか", "ません", "ませんでした"])
        combine(["げんき", "おげんき", "だいじょうぶ", "にほんご", "おいしい", "そう", "すき",
                 "かわいい", "ほんとう", "なん", "おひさしぶり", "おつかれさま", "ごちそうさま"],
                ["です", "ですか", "でした", "ですね", "ですよ"])
        combine(["まって", "ちょっとまって", "おしえて", "たすけて", "がんばって", "みて"], ["ください"])
        return phrases
    }()

    private static let syllables: [String: Character] = {
        var table: [String: Character] = [:]
        for (prefix, row) in [
            ("", "あいうえお"), ("k", "かきくけこ"), ("g", "がぎぐげご"),
            ("s", "さしすせそ"), ("z", "ざじずぜぞ"), ("t", "たちつてと"),
            ("d", "だぢづでど"), ("n", "なにぬねの"), ("h", "はひふへほ"),
            ("b", "ばびぶべぼ"), ("p", "ぱぴぷぺぽ"), ("m", "まみむめも"),
            ("r", "らりるれろ")
        ] {
            for (vowel, kana) in zip("aiueo", row) { table[prefix + String(vowel)] = kana }
        }
        for (key, value) in ["ya": "や", "yu": "ゆ", "yo": "よ", "wa": "わ", "wo": "を",
                             "shi": "し", "chi": "ち", "tsu": "つ", "fu": "ふ", "ji": "じ"] {
            table[key] = Character(value)
        }
        return table
    }()

    private static let glides: [String: String] = {
        var table: [String: String] = [:]
        for (prefix, base) in [
            ("ky", "き"), ("gy", "ぎ"), ("sh", "し"), ("sy", "し"),
            ("ch", "ち"), ("ty", "ち"), ("cy", "ち"), ("j", "じ"), ("jy", "じ"),
            ("zy", "じ"), ("ny", "に"), ("hy", "ひ"), ("by", "び"), ("py", "ぴ"),
            ("my", "み"), ("ry", "り")
        ] {
            for (vowel, kana) in zip("auo", "ゃゅょ") { table[prefix + String(vowel)] = base + String(kana) }
        }
        return table
    }()

    private static func parse(_ input: [UInt8]) -> String? {
        var result = ""
        var i = 0
        while i < input.count {
            let first = input[i]
            let next: UInt8 = i + 1 < input.count ? input[i + 1] : 0
            if first == 110 && !"aiueoy".utf8.contains(next) {
                // ni → に, nni → んに, n/nn before another consonant → ん.
                i += 1
                if next == 110 && (i + 1 == input.count || !"aiueoy".utf8.contains(input[i + 1])) {
                    i += 1
                }
                result += "ん"
                continue
            }
            if (first == next && "bcdfghjkpqrstz".utf8.contains(first)) ||
                (first == 116 && input[i...].starts(with: "tch".utf8)) {
                result += "っ"
                i += 1
                continue
            }
            var matched = false
            for length in stride(from: min(3, input.count - i), through: 1, by: -1) {
                let key = String(decoding: input[i..<(i + length)], as: UTF8.self)
                if let kana = syllables[key] { result.append(kana) }
                else if let glide = glides[key] { result += glide }
                else { continue }
                matched = true
                i += length
                break
            }
            guard matched else { return nil }
        }
        return result
    }
}
