import Foundation

// Offline. No IMK, keyboard monitoring, editing clients, or user data.
let clock = ContinuousClock()
let start = clock.now
let detector = try LayoutDetector.bundled()
let load = start.duration(to: clock.now)
let positive = [
    "su3cla87": "你好嗎", "su3cl3a87": "你好嗎", "su3cl3": "你好",
    "vu,4vu,4su3": "謝謝你", "g4ru,4": "世界", "284ru8cl3": "大家好",
    "su3cl3g4ru,4": "你好世界", "y94ru04": "再見", "hk4g4": "測試",
    "5j/ jp6": "中文", "gj bj4z83": "輸入法", "gjbj4z83": "輸入法", "vu,4vu,4": "謝謝"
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

let negative = [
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
for _ in 0..<count {
    let length = randomIndex(10) + 5
    let token = String(decoding: (0..<length).map { _ in alphabet[randomIndex(alphabet.count)] }, as: UTF8.self)
    if detector.detect(token) != nil { hits += 1 }
}
precondition(hits <= 5, "synthetic token regressions: \(hits)")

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
print("Model load: \(load), mean positive inference: \(inference / converted)")
