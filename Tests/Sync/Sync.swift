import Foundation

@main
struct Test {
    static func main() {
        let key = InputEngine.conversionKey
        if CommandLine.arguments.count == 3,
            CommandLine.arguments[1].hasPrefix("local.KanaBopoA.TemporaryTest.")
        {
            let d = UserDefaults(suiteName: CommandLine.arguments[1])!
            d.set(CommandLine.arguments[2] == "1", forKey: key)
            d.synchronize()
            return
        }
        let domain = "local.KanaBopoA.TemporaryTest." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        let engine = InputEngine(
            backend: .init(
                enabledSources: { [InputChoice(id: InputChoice.mcDomain, name: "Test", symbol: "注")] },
                currentID: { nil }, select: { _ in false },
                readSimplified: { CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? Bool }))
        engine.enableConversion(true)
        engine.start()
        for value in [true, false, true, false] {
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            helper.arguments = [domain, value ? "1" : "0"]
            let start = Date()
            try! helper.run()
            while Date().timeIntervalSince(start) < 3.5 && engine.simplified != value {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
            }
            helper.waitUntilExit()
            print(
                "Cross-process mode", value, engine.simplified as Any, Int(Date().timeIntervalSince(start) * 1000),
                "ms")
            precondition(engine.simplified == value)
        }
        for value in [true, true, false, false] {
            precondition(InputEngine.writeConversion(value, domain: domain))
            precondition(CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? Bool == value)
        }
        print("PASS • persistent idempotent writes, temporary domain")
        engine.stop()
    }
}
