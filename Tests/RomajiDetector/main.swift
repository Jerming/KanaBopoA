import Foundation

let examples = [
    "AIUEO": "あいうえお", "KONNICHIWA!": "こんにちは！", "ARIGATOU": "ありがとう",
    "aiueo": "あいうえお", "Aiueo": "あいうえお", "Konnichiwa!": "こんにちは！",
    "konnichiha": "こんにちは", "konnichiwa": "こんにちは", "konnitiwa": "こんにちは",
    "konbanwa": "こんばんは", "konnbannha": "こんばんは", "ohayougozaimasu": "おはようございます",
    "sumimasen": "すみません", "sumimasenn": "すみません", "nihongo": "にほんご",
    "Nihongo?": "にほんご？", "nihonngo": "にほんご", "arigatou": "ありがとう",
    "arigatougozaimashita": "ありがとうございました", "onegaisimasu": "おねがいします",
    "yoroshikuonegaishimasu": "よろしくおねがいします", "hajimemashite": "はじめまして",
    "hazimemasite": "はじめまして", "ittekimasu": "いってきます",
    "itterasshai": "いってらっしゃい", "gakkou": "がっこう", "okyakusama": "おきゃくさま",
    "chottomattekudasai": "ちょっとまってください", "tyottomattekudasai": "ちょっとまってください",
    "daijoubudesuka!?": "だいじょうぶですか！？", "daizyoubu": "だいじょうぶ",
    "shucchou": "しゅっちょう", "shutchou": "しゅっちょう", "wakatta": "わかった",
    "Ogenkidesuka?": "おげんきですか？", "ganbatte": "がんばって", "gannbatte": "がんばって",
    "wakarimasenn": "わかりません", "wakarimasendeshita": "わかりませんでした",
    // Novel stems outside the short-expression whitelist.
    "Ikuradesuka?": "いくらですか？", "keikakudeshita": "けいかくでした",
    "osewaninarimasu": "おせわになります", "asobimasenka": "あそびませんか",
    "yoyakushimashita": "よやくしました", "kitekudasai": "きてください",
    "takasugimasu": "たかすぎます", "mizuwoonegaishimasu": "みずをおねがいします",
    "hashiritaidesu": "はしりたいです", "hashirimashou": "はしりましょう",
    "basunimaniaimasendeshita": "ばすにまにあいませんでした"
]
for (raw, expected) in examples {
    precondition(RomajiDetector.detect(raw) == expected, "Unexpected result for \(raw)")
}
let rejected = [
    "", "a", "ai", "to", "no", "go", "to no go", "aiue", "AIUEO_URL", "TOKYO", "SUSHI", "HELLO", "HTTP", "JAPAN", "AIUEO.NET", "aiUEo", "nihonGo",
    "sushi", "sushi!", "anime", "Tokyo", "tokyo", "toukyou", "romaji", "kawaii", "kawaii?",
    "ramen", "sake", "karaoke", "samurai", "ninja", "katakana", "hiragana", "pokemon", "emoji",
    "banana", "Canada", "tomato", "casino", "motto", "piano", "tuna", "hello", "world", "sense", "matte",
    "adesuka", "aadesuka", "nnnndesuka", "kakkudesuka()", "hellodesuka", "TokyoDesuka",
    "ikuradesuk", "asobimasenk", "git/yoyakushimashita", "ikuradesuka.net", "mizuwoonegaishimasu#",
    "aiueo.com", "https://nihongo", "name@nihongo", "nihongo?x=1", "aiueo/nihongo", "#aiueo",
    "my_aiueo", "aiueo()", "aiueo;", "(aiueo)", "aiueo2", "0xaiueo", "aiueo=", "aiueo.",
    " aiueo", "aiueo ", "aiueo\n", "nihongo\t", "aiueo!!!", "konnichiw", "ohayougozaimas",
    "konnichiwaX", "nihongoX", "aiueok", "arigat", "fooaiueo", "aiueobar", "arigatouarigatou",
    "すみません", "あaiueo", "ａｉｕｅｏ", "我nihongo", "nihongo？", "su3cla87", "aiueo🚲",
    String(repeating: "k", count: 10000)
]
for raw in rejected {
    precondition(RomajiDetector.detect(raw) == nil, "False positive: \(raw)")
}
print("RomajiDetector: \(examples.count) recognized, \(rejected.count) rejected")

#if CHECK_SYSTEM_DICTIONARY
let dictionary = try String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8).split(separator: "\n")
let hits = dictionary.filter { RomajiDetector.detect(String($0)) != nil }
print("System English dictionary: \(hits.count) / \(dictionary.count)")
precondition(hits.isEmpty, "Dictionary false positives: \(hits.prefix(12))")
#endif
