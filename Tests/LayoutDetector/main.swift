import Foundation

// Offline. No IMK, keyboard monitoring, editing clients, or user data.
let clock = ContinuousClock()
let start = clock.now
let detector = try LayoutDetector.bundled()
let load = start.duration(to: clock.now)
let positive = [
    "p7 vu,4vu,48 ": "嗯 謝謝啊", "i6 2u04sl3i ": "哦 電腦喔",
    "i6 vu,4vu,48 ": "哦 謝謝啊", "I6 VU,4VU,48 ": "哦 謝謝啊", "i6 2u04sl38 ": "哦 電腦啊",
    "su3cla87": "你好嗎", "su3cl3a87": "你好嗎", "su3cl3": "你好",
    "vu,4vu,4su3": "謝謝你", "g4ru,4": "世界", "284ru8cl3": "大家好",
    "su3cl3g4ru,4": "你好世界", "y94ru04": "再見", "hk4g4": "測試",
    "5j/ jp6": "中文", "gj bj4z83": "輸入法", "gjbj4z83": "輸入法", "vu,4vu,4": "謝謝",
    "ao6m/48 ": "沒用啊", "ao6m/48": "沒用啊", "ao6m/48!": "沒用啊！",
    "D9 xk7a87?": "開了嗎？", "d9 xk7a87?": "開了嗎？", "Su3cl3.": "你好。",
    "SU3CL3?": "你好？", "SU3CLA87": "你好嗎", "D9 XK7A87?": "開了嗎？",
    "Okay SU3CL3": "Okay 你好", "OK SU3CL3 G4RU,4!": "OK 你好 世界！",
    "su3cl3g4ur,4": "你好世界", "vm,6vul4g86j5;4w94?": "學校啥狀態？",
    "vm,6vul4g865j;4w94?": "學校啥狀態？",
    "204sl3hk4g4": "電腦測試", "2u04sl3e03xu3": "電腦管理",
    "vm,6vul4c06ru/4.": "學校環境。", "vm,6vul4g865;4w94?": "學校啥狀態？",
    "us3cl38 ek ek ": "你好啊哥哥", "us3cl38 ek ek": "你好啊哥哥",
    "vu,4vu,4su3??? ao6m/48 ": "謝謝你？？？沒用啊",
    "vu,4vu,4su3??? ao6m/48": "謝謝你？？？沒用啊",
    "su3cl3!!g4ru,4": "你好！！世界", "su3cl3? y94ru04": "你好？再見",
    "Su3cla87?": "你好嗎？", "Vu,4vu,4su3!": "謝謝你！", "Y94ru04.": "再見。",
    "vm,6vul4gk6ak7g6c.4d9 cjo4?": "學校什麼時候開會？",  // 26 keys plus punctuation
    "fu/3jp4vm,6vul4gk6ak7g6c.4d9 cjo4?": "請問學校什麼時候開會？",
    "au/6wu0 vm,6vul4gk6ak7g6c.4g;4dk4?": "明天學校什麼時候上課？",
    "au/6su06vm,6vul4gk6ak7g6c.4tj/6ru04?": "明年學校什麼時候重建？", // exactly 36 bytes
    "i 2u04sl3a87?": "喔電腦嗎？", "I 2U04SL3A87?": "喔電腦嗎？",
    "i su3cl3a87!": "喔你好嗎！", "p d9 xk7a87?": "恩開了嗎？",
    "ji3dk3u3u4fu3d04gj ?": "我可以一起看書？",  // 3 singletons plus 2 multi-character entries
    "ji3dk3u3u4fu3d04gj?": "我可以一起看書？",
    "Okay su3cl3": "Okay 你好", "hi gj bj4z83": "hi 輸入法", "OK su3cl3!": "OK 你好！",
    "Thanks su3cl3 g4ru,4!": "Thanks 你好 世界！", "Oh su3cl3 vu,4vu,4su3!": "Oh 你好 謝謝你！",
    "Hey su3cl3 ii6su3cl3g4ru,4?": "Hey 你好 哦你好世界？",
    "su3cl3 i6su3cl3g4ru,4?": "你好 哦你好世界？", "ii6su3cl3g4ru,4?": "哦你好世界？",
    "Thankyou y94ru04 ii6vu,4vu,4y94ru04?": "Thankyou 再見 哦謝謝再見？"
]
for (token, word) in positive {
    let hit = detector.detect(token)
    precondition(hit?.word == word, "unexpected decoding for test case \(token)")
}
// The two motivating cases were both withheld from the synthetic ML training
// set. Check the feature extraction, trained weights, score and tone repair.
let repair = detector.detect("su3cla87")!
precondition(repair.missing == "3" && repair.reading == "ㄋㄧˇ　ㄏㄠˇ　ㄇㄚ˙")
precondition(abs(repair.score - 0.9986135807795053) < 1e-6)
let exact = detector.detect("su3cl3a87")!
precondition(exact.missing.isEmpty && exact.reading == repair.reading)
precondition(abs(exact.score - 0.999865663992127) < 1e-6)

let firstTone = detector.detect("ao6m/48 ")!
precondition(firstTone.reading == "ㄇㄟˊ　ㄩㄥˋ　ㄚ" && firstTone.score >= 0.985)
precondition(detector.detect("ao6m/48")?.reading == firstTone.reading)
precondition(detector.detect("D9 xk7a87?")?.reading == "ㄎㄞ　ㄌㄜ˙　ㄇㄚ˙")
precondition(detector.detect("D9 xk7a87?")?.score == detector.detect("d9 xk7a87")?.score)
let mixed = detector.detect("Hey su3cl3 ii6su3cl3g4ru,4?")!
precondition(mixed.reading == "ㄋㄧˇ　ㄏㄠˇ ㄛˊ　ㄋㄧˇ　ㄏㄠˇ　ㄕˋ　ㄐㄧㄝˋ")
precondition(mixed.score >= 0.995 && mixed.missing.isEmpty)
let swapped = detector.detect("su3cl3g4ur,4")!
precondition(swapped.transposed && swapped.missing.isEmpty)
precondition(swapped.reading == detector.detect("su3cl3g4ru,4")?.reading)

let medial = detector.detect("204sl3hk4g4")!
precondition(medial.missing == "u" && !medial.transposed)
precondition(medial.reading == detector.detect("2u04sl3hk4g4")?.reading)
precondition(detector.detect("vm,6vul4c06ru/4")?.missing == "j")

let opening = detector.detect("i 2u04sl3a87?")!
precondition(opening.score >= 0.995 && opening.missing.isEmpty && !opening.transposed)
precondition(opening.reading == "ㄛ　ㄉㄧㄢˋ　ㄋㄠˇ　ㄇㄚ˙" && opening.word == "喔電腦嗎？")

let negative = [
    ".3 2u04sl3- ", "-4 2u04sl38 ", "i6 2u04sl3. ", "i6 2u04sl3- ", "i6 2u04sl3.8 ",
    "i6 2u04sl3 8 ", "i6  2u04sl38 ", "i6 2u04sl38", "i6 2u04sl38  ", "i6 2u04sl38 !",
    "i6 su3cl3.8 ", "i6 su3cl3 8 ", "i6 su3cl38", "i6 su3cl38  ", "i6  su3cl38 ", "i6 sudo8 ",
    "i6 su3cla878 ", "i6 su3cl3.com8 ", "sudo i6 su3cl38 ", "i6 https://su3cl38 ",
    "i6 su3cl3?8 ", "i6 su3cL38 ", "i6 su3cl38 !",
    "i su3cl3", "i su3cla87?", "i 2u04sl3a87.com", "i 2u04sl3a87??", "i  2u04sl3a87?",
    "i coffee", "i need 2k7a87", "I 2u04SL3A87?", "p echo", "p git status",
    "fu/3jp4vm,6vul4gk6ak7g6c.4d9 cjo4??", "fu/3jp4vm,6vul4gk6ak7g6c.4d9 cjo",
    "fu/3jp4vm,6vul4gk6ak7g6c.4d9 cjo4.com", "su3cl3g4ru,4su3cl3g4ru,4su3cl3",
    "au/6su06vm,6vul4gk6ak7g6c.4tj/6ru04?!", // exceeds the 36-byte bound
    "204sl3", "204sl3e03xu3", "vm,6vul4c06ru/6", "204sl3hk4g4.com",
    "vm,6vul4w06m06", // either 團員 or 田園 could complete this phrase
    "vm,6vul4s06a03", // two different syllables could be missing a medial
    "vm,6vul4c06ru/4 g4ru,4", // do not repair a substring in a mixed token
    "us3cl38 ek xx", "us3cl38 ek ex", "us3cl38 ek e", "us3cl38 ek  ek",
    "su3cl3???? g4ru,4", "su3cl3???  g4ru,4", "su3cl3?! g4ru,4", "su3cl3??? echo",
    "sudo??? su3cl3", "test!!!su3cl3", "su3cl3!!! git", "su3cl3??? y94ru04.com",
    "su3cl3??? su3cla87", "su3cl3??? us3cl3g4ru,4", "su3cl3??? g4ru,4??? y94ru04",
    "git su3cl3", "echo su3cl3", "sudo su3cl3", "rm su3cl3", "nl su3cl3", "fm su3cl3", "ul su3cl3",
    "nice su3cl3", "yes su3cl3", "curl su3cl3", "let su3cl3", "if su3cl3", "foo su3cl3",
    "hello su3cl3.com", "hi https://example.com/su3cl3?", "hey su3cl3 id@example.com",
    "Hi id42 su3cl3", "wow su3cl3 gpt4", "thanks su3cl3 x86_64", "Hello su3cl3 -v",
    "Thanks su3cl3 ghp_a1b2c3d4", "Okay su3cl3 su3cl3 su3cl3", "Hi  su3cl3", "hI su3cl3",
    "ok su3cl3  su3cl3", "Hi su3cl3 /su3cl3", "hi su3cl3 su3cl3.com", "hi su3cl3 hi",
    "Hi su3cl3 i6", "Hey su3cl3 ii6su3cl3?", "Hey su3cl3 iii6su3cl3g4ru,4?",
    "wow ii6su3cla87", "hi ao6m/48 ", "Hey su3cl3 su3cla87?", "Hi su3cl3 su3cl3??",
    "Thankyou y94ru04 ii6vu,4vu,4y94ru04?!", "Hey y94ru04 ii6vu,4vu,4y94ru04?!",
    "g4ur,4", "us3cl3g4ur,4", "su3cl3g4ur,4 su3cl3", "vm,6vul4j5;4", "g86vm,6vul45j;4w94",
    "SU3cL3?", "SU3CL3.com", "SU3CL3@EXAMPLE.ORG", "SU3CL3_123", "GIT SU3CL3", "X86_64",
    "UTF8", "SHA256", "AB12CD34", "ABCDEF1234", "HTTPS://A.COM/SU3CL3", "HKEY_LOCAL_MACHINE",
    "D9 xK7a87?", "Su3cL3", "Su3cl3.com", "https://example.com/su3cl3?",
    "Su3cl3@site.tw", "v4.3.6?", "Go1234!", "Gpt4?", "ABC123?", "git/Su3cl3!", "Su3cl3??",
    "Su3cl3.?", "D9  xk7a87?", "ao6m/48  ", "ao6m/48  ?", "su3cl3u", "Su3cl3 ?", "ao6m/48?!",
    "vm,6vul4gk6ak7g6c.4d9 cjo4??", "vm,6vul4gk6ak7g6c.4d9 cjo48", "vm,6vul4gk6ak7g6c.4d9 cjo48?",
    "", "su3", "su3cl", "su3cla8", "su3cl3 ", " su3cl3", "su3 cl3", "su3  cl3", "su3cL3",
    "5j/  jp6", "中文su3cla87", "👋su3cl3", "su3cl3\n", "su3cl3\t", "a\u{301}su3cl3",
    "gpt4", "gpt4o", "abc123", "sushi", "anime", "tokyo", "Tokyo", "sakura", "nihongo",
    "arigatou", "konnichiwa", "macbook", "macos27", "hello", "hello world", "candyhouse", "こんにちは",
    "localhost:3000", "user@abc.com", "https://a.com/su3cla87", "su3cl3.com", "su3cl3@example.org",
    "su3cl3/a.txt", "./su3cl3", "www.su3cl3", "/su3cl3", "su3cl3.com4", "foo.su3cl3", "git/su3cl3",
    "let x = su3cla87", "a=su3cl3", "git add .", "foo_bar", "$su3cl3", "su3cl3()", "sku-su3cl3",
    "v4.0.2", "v4.3.6", "0xf43a7", "0x1234", "301746", "1a2b3c4d", "12345678", "a1b2c3d4",
    "g4g4", "j3b94", "u4u4u4u4", "x86_64", "utf8", "sha256", "192.168.1.3", "2026/4/3",
    "a4b3c7", "ab12cd34", "s3://my-bucket", "su3cl3su3cl3su3cl3su3cl3su3cl3"
]
for token in negative {
    precondition(detector.detect(token) == nil, "unexpected correction of test case \(token)")
}

// A repeatable sample independent of the Python training generator. Include
// identifiers with digits and arbitrary lengths to exercise the full gate.
var seed: UInt64 = 402
func randomIndex(_ n: Int) -> Int {
    seed = seed &* 6364136223846793005 &+ 1
    return Int(seed >> 32) % n
}
let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789".utf8)
let count = 250_000
var hits = 0
var sentenceHits = 0
var mixedHits = 0
for i in 0..<count {
    let length = randomIndex(10) + 5
    let token = String(decoding: (0..<length).map { _ in alphabet[randomIndex(alphabet.count)] }, as: UTF8.self)
    if detector.detect(token) != nil { hits += 1 }
    let sentence = token.prefix(1).uppercased() + token.dropFirst() + ["?", "!", "."][i % 3]
    if detector.detect(sentence) != nil { sentenceHits += 1 }
    if detector.detect("Hey su3cl3 " + sentence) != nil { mixedHits += 1 }
}
precondition(hits <= 5, "synthetic token regressions: \(hits)")
precondition(sentenceHits <= 5, "punctuated synthetic token regressions: \(sentenceHits)")
precondition(mixedHits <= 5, "mixed synthetic token regressions: \(mixedHits)")
// Preserve the previous three random streams. Probe the expanded window
// separately, including first-tone openers followed by unrelated tokens.
var longHits = 0
var vowelHits = 0
for _ in 0..<count {
    let length = randomIndex(10) + 27
    let token = String(decoding: (0..<length).map { _ in alphabet[randomIndex(alphabet.count)] }, as: UTF8.self)
    if detector.detect(token) != nil { longHits += 1 }
    if detector.detect("i " + token.prefix(12) + "?") != nil { vowelHits += 1 }
}
precondition(longHits <= 5 && vowelHits <= 5, "long synthetic hits \(longHits), vowel hits \(vowelHits)")
var converted = 0
let inference = clock.measure {
    for _ in 0..<1_000 {
        for token in positive.keys where detector.detect(token) != nil {
            converted += 1
        }
    }
}
precondition(converted == positive.count * 1_000)
print("PASS • LayoutDetector: \(positive.count) readings, \(negative.count) controls, \(hits)/\(count) synthetic hits")
print("Capitalized synthetic inputs with punctuation: \(sentenceHits)/\(count) hits")
print("One known group followed by synthetic inputs: \(mixedHits)/\(count) hits")
print("Long synthetic inputs: \(longHits)/\(count) hits, first-tone openers: \(vowelHits)/\(count) hits")
print("Model load: \(load), mean positive inference: \(inference / converted)")
