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
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name(CommandLine.arguments[1]), object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        let domain = "local.KanaBopoA.TemporaryTest." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        let freshDomain = "local.KanaBopoA.TemporaryTest." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: freshDomain) }
        precondition(InputEngine.readConversion(domain: freshDomain) == nil)
        precondition(!InputEngine.writeConversion(true, domain: freshDomain))
        precondition(InputEngine.readConversion(domain: freshDomain, initial: false) == false)
        precondition(InputEngine.readConversion(domain: freshDomain) == nil)
        precondition(InputEngine.writeConversion(false, domain: freshDomain, create: true))
        precondition(InputEngine.readConversion(domain: freshDomain) == false)
        precondition(InputEngine.writeConversion(true, domain: freshDomain, create: true))
        precondition(InputEngine.readConversion(domain: freshDomain) == true)
        precondition(InputEngine.readConversion(domain: domain) == nil)
        let bad = UserDefaults(suiteName: freshDomain)!
        bad.set("invalid", forKey: key)
        bad.synchronize()
        precondition(InputEngine.readConversion(domain: freshDomain, initial: false) == nil)
        precondition(!InputEngine.writeConversion(false, domain: freshDomain, create: true))
        precondition(bad.string(forKey: key) == "invalid")
        print("PASS • integrated first use and malformed value protection in an isolated domain")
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

        let integrated = InputEngine(backend: .init(
            enabledSources: { [InputChoice(id: InputChoice.integratedDomain, name: "Test", symbol: "注")] },
            currentID: { nil }, select: { _ in false }, readSimplified: { nil },
            integrated: .init(read: { InputEngine.readConversion(domain: domain) }, write: nil),
            conversionNotification: Notification.Name(domain)))
        integrated.enableConversion(true)
        integrated.start()
        let waitForFirstRead = Date().addingTimeInterval(1)
        while Date() < waitForFirstRead && integrated.simplified == nil {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        precondition(integrated.simplified == false)
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        helper.arguments = [domain, "1"]
        let deadline = Date().addingTimeInterval(1)
        try! helper.run()
        while Date() < deadline && integrated.simplified != true {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        helper.waitUntilExit()
        precondition(helper.terminationStatus == 0 && integrated.simplified == true)
        integrated.stop()
        print("PASS • integrated engine change notification before the polling interval")
    }
}
