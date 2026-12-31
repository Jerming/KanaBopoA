import Foundation

// Resolve the built app's resources without launching or registering it.
let bundle = Bundle.main
let language = CommandLine.arguments[1]
let title = bundle.localizedString(forKey: "About 小古注音…", value: nil, table: nil)
precondition(Locale.preferredLanguages.first?.hasPrefix(language) == true)
precondition(bundle.preferredLocalizations.first == (language == "zh-Hant" ? language : "en"))
precondition(title == (language == "zh-Hant" ? "關於小古注音…" : "About 小古注音…"))
let files = bundle.urls(forResourcesWithExtension: "txt", subdirectory: "Notices") ?? []
let names = Set(files.map { $0.deletingPathExtension().lastPathComponent })
precondition(names.isSuperset(of: ["XiaoGu", "McBopomofo", "Acknowledgements", "OpenCC"]))
for file in files {
    let text = try String(contentsOf: file, encoding: .utf8)
    precondition(!text.isEmpty)
}
let credits = bundle.url(forResource: "Credits", withExtension: "rtf")!
let rtf = try String(contentsOf: credits, encoding: .ascii)
precondition(rtf.contains("https://github.com/Jerming/guBopomofo"))
precondition(rtf.contains("https://github.com/openvanilla/McBopomofo"))
precondition(rtf.contains(#"HYPERLINK "https://jp.candyhouse.co""#))
precondition(rtf.contains("Sponsored by CANDY HOUSE"))
print("PASS \(language) · \(title) · \(names.count) notices and localized credits")
