import Foundation

@main
struct TestUpdate {
    @MainActor
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let location = root.appendingPathComponent("Fixture.app", isDirectory: true)
        try manager.createDirectory(at: location, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        precondition(BundledInput.action(prior: nil, build: "16", present: false, offered: false) == .install)
        precondition(BundledInput.action(prior: nil, build: "16", present: false, offered: true) == .none)
        precondition(BundledInput.action(prior: "15", build: "16", present: true, offered: true) == .update)
        precondition(BundledInput.action(prior: "16", build: "16", present: true, offered: true) == .none)
        precondition(BundledInput.action(prior: "15", build: "16", present: false, offered: true) == .none)
        precondition(BundledInput.needsActivation(prior: "15", enabled: false, awaiting: false))
        precondition(BundledInput.needsActivation(prior: "16", enabled: false, awaiting: true))
        precondition(!BundledInput.needsActivation(prior: "16", enabled: true, awaiting: true))
        precondition(!BundledInput.needsActivation(prior: "16", enabled: false, awaiting: false))
        precondition(!BundledInput.needsActivation(prior: "17", enabled: false, awaiting: true))
        print("PASS • automatic first launch, no repeat after removal, managed upgrade")
        try await testApproval()
        try await testSourceCheck()
        try testKeyboardIndex(root)
        try testMigration(root)
        let marker = location.appendingPathComponent("original")
        try Data().write(to: marker)
        let rollback = try UpdateTransaction(at: location)
        try manager.createDirectory(at: rollback.staged, withIntermediateDirectories: false)
        do {
            try await rollback.install { url in
                precondition(url == location && !manager.fileExists(atPath: marker.path))
                throw CocoaError(.executableNotLoadable)
            }
            preconditionFailure("Failed launch should restore the original")
        } catch UpdateTransaction.Failure.launch {}
        rollback.cleanUp()
        precondition(manager.fileExists(atPath: marker.path))
        let stale = try UpdateTransaction(at: location)
        try manager.createDirectory(at: stale.staged, withIntermediateDirectories: false)
        let success = try UpdateTransaction(at: location)
        try manager.createDirectory(at: success.staged, withIntermediateDirectories: false)
        try await success.install { _ in precondition(!manager.fileExists(atPath: marker.path)) }
        success.finish()
        do {
            try await stale.install { _ in preconditionFailure("Replaced app must be left alone") }
            preconditionFailure("A second installer must abort")
        } catch UpdateTransaction.Failure.changed {}
        stale.cleanUp()
        let remaining = try manager.contentsOfDirectory(atPath: root.path)
        precondition(remaining == ["Fixture.app"] && !manager.fileExists(atPath: marker.path))
        print("PASS • replacement, failed launch rollback, stale installer and cleanup")
    }

    @MainActor
    static func testApproval() async throws {
        var requests = 0, ticks = 0, modeRequests = 0
        let delayed = try await BundledInput.activate(request: { requests += 1 }, enableMode: {
            guard ticks >= 12 else { return false }
            modeRequests += 1
            return true
        }, ready: { ticks >= 14 }, pause: { ticks += 1 })
        precondition(delayed && requests == 1 && ticks == 14 && modeRequests == 1)
        // An explicit repair must not short-circuit on a stale enabled flag.
        let repaired = try await BundledInput.activate(request: { requests += 1 }, enableMode: { true },
                                        ready: { true }, pause: { fatalError() })
        precondition(repaired && requests == 2)
        let refused = try await BundledInput.activate(request: { requests += 1 }, enableMode: { false },
                                        ready: { false }, pause: { ticks += 1 })
        precondition(!refused && requests == 3 && modeRequests == 1 && ticks == 134)
        let invisible = try await BundledInput.activate(request: { requests += 1 }, enableMode: { true },
                                        ready: { false }, pause: { ticks += 1 })
        precondition(!invisible && requests == 4 && ticks == 254)
        print("PASS • explicit re-enable, delayed approval, refusal and unconfirmed editor list")
    }

    @MainActor
    static func testSourceCheck() async throws {
        let domain = InputChoice.integratedDomain
        let source = InputChoice(id: domain + ".KanaBopoA.Bopomofo", name: "小古注音", symbol: "注",
                                 bundleID: domain, modeID: domain + ".Bopomofo")
        let plain = InputChoice(id: domain + ".KanaBopoA.PlainBopomofo", name: "小古注音", symbol: "注",
                                bundleID: domain, modeID: domain + ".PlainBopomofo")
        let us = "com.apple.keylayout.US"
        precondition(BundledInput.availability(standard: nil, editorIDs: [source.id]) == .disabled)
        precondition(BundledInput.availability(standard: plain, editorIDs: [plain.id]) == .disabled)
        precondition(BundledInput.availability(standard: source, editorIDs: nil) == .unknown)
        precondition(BundledInput.availability(standard: source, editorIDs: []) == .unknown)
        precondition(BundledInput.availability(standard: source, editorIDs: [us, domain, plain.id]) == .missing)
        precondition(BundledInput.availability(standard: source, editorIDs: [us, domain, source.id]) == .available)
        let values: [BundledInput.Availability] = [.disabled, .unknown, .missing, .available]
        for first in values {
            for second in values {
                var ticks = 0
                let repair = try await BundledInput.needsRepair(read: { ticks == 0 ? first : second },
                                                               pause: { ticks += 1 })
                precondition(repair == (first == .missing && second == .missing))
                precondition(ticks == (first == .missing ? 1 : 0))
            }
        }
        print("PASS • dual source verification, all 16 transitions including removal and transient mismatch")
    }

    @MainActor
    static func testKeyboardIndex(_ parent: URL) throws {
        let fm = FileManager.default
        enum Kind {
            case current, legacy, apple, partial, pathOnly, missingMode, newer, sameAge
            case unknown, missing, symlink, hardLink, oversized, empty
        }
        struct Record: Equatable {
            let inode: UInt64
            let size: UInt64
            let modified: Date
            let permissions: Int
            let content: Data?
        }

        // Compare identity and modification time as well as bytes. Never follow a fixture link.
        func snapshot(_ directory: URL) throws -> [String: Record] {
            var records = [String: Record]()
            for path in try fm.subpathsOfDirectory(atPath: directory.path) {
                let file = directory.appendingPathComponent(path)
                let attrs = try fm.attributesOfItem(atPath: file.path)
                let type = attrs[.type] as? FileAttributeType
                guard type != .typeDirectory else { continue }
                let size = (attrs[.size] as! NSNumber).uint64Value
                let bytes = type == .typeRegular ? try Data(contentsOf: file) : nil
                records[path] = Record(inode: (attrs[.systemFileNumber] as! NSNumber).uint64Value,
                                       size: size, modified: attrs[.modificationDate] as! Date,
                                       permissions: (attrs[.posixPermissions] as! NSNumber).intValue,
                                       content: bytes)
            }
            return records
        }

        func run(main: Kind = .current, settings: Kind = .legacy, running: Bool = false,
                 expected: KeyboardIndex.Result? = nil, clients: Bool = false) throws {
            let home = parent.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
            let root = home.appendingPathComponent("Caches", isDirectory: true)
            let ext = root.appendingPathComponent("com.apple.Keyboard-Settings.extension", isDirectory: true)
            let input = home.appendingPathComponent("Library/Input Methods/KanaBopoAIME.app", isDirectory: true)
            let old = input.deletingLastPathComponent().appendingPathComponent("McBopomofo.app", isDirectory: true)
            let filename = "com.apple.IntlDataCache.le.kbdx"
            try fm.createDirectory(at: ext, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: home) }
            try fm.createDirectory(at: input, withIntermediateDirectories: true)
            for dir in [root, ext, input] { try Data("keep".utf8).write(to: dir.appendingPathComponent("other")) }

            func index(_ records: [String]) -> Data {
                var data = Data([0x64, 0x63, 0x61, 0x63, 0x78, 0x64, 0x62, 0x6b, 0x25, 0, 0, 0, 0x58, 0x44, 0x42, 0x4b])
                for entry in ["com.apple.inputmethod.TCIM", "/System/Library/Input Methods/TCIM.app/"] + records {
                    data.append(contentsOf: entry.utf8)
                    data.append(0)
                }
                data.count = max(4096, data.count)
                return data
            }
            let current = index([input.path + "/", InputChoice.integratedDomain, InputChoice.integratedDomain + ".Bopomofo"])
            let legacy = index([old.path + "/", InputChoice.mcDomain, InputChoice.mcDomain + ".Bopomofo"])
            let date = Date(timeIntervalSinceReferenceDate: 790_000_000)
            func write(_ kind: Kind, in dir: URL, fallback: Data) throws {
                let file = dir.appendingPathComponent(filename)
                let other = dir.appendingPathComponent("linked")
                var target = file
                switch kind {
                case .current: try current.write(to: file)
                case .legacy, .newer, .sameAge: try legacy.write(to: file)
                case .apple: try index([]).write(to: file)
                case .partial: try index([InputChoice.integratedDomain]).write(to: file)
                case .pathOnly: try index([input.path + "/"]).write(to: file)
                case .missingMode: try index([input.path + "/", InputChoice.integratedDomain]).write(to: file)
                case .unknown:
                    var invalid = fallback
                    invalid[0] = 0xff
                    try invalid.write(to: file)
                case .missing: return
                case .symlink:
                    try fallback.write(to: other)
                    try fm.createSymbolicLink(at: file, withDestinationURL: other)
                    target = other
                case .hardLink:
                    try fallback.write(to: file)
                    try fm.linkItem(at: file, to: other)
                case .oversized:
                    try fallback.write(to: file)
                    let handle = try FileHandle(forWritingTo: file)
                    defer { try? handle.close() }
                    try handle.truncate(atOffset: 4 * 1024 * 1024 + 1)
                case .empty: try Data().write(to: file)
                }
                let modified = dir == root || kind == .sameAge ? date : date.addingTimeInterval(kind == .newer ? 120 : -120)
                try fm.setAttributes([.posixPermissions: 0o600, .modificationDate: modified], ofItemAtPath: target.path)
            }
            @discardableResult
            func client(_ name: String, _ kind: Kind) throws -> URL {
                let dir = root.appendingPathComponent(name, isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try write(kind, in: dir, fallback: legacy)
                try Data("keep".utf8).write(to: dir.appendingPathComponent("other"))
                return dir
            }
            try write(settings, in: ext, fallback: legacy)
            try write(main, in: root, fallback: current)
            // A settings-only repair must leave even a clearly stale client alone.
            try client("com.apple.MenuBarAgent", .apple)
            if clients {
                try client("talagent", .legacy)
                try client("org.example.Editor", .apple)
                for kind in [Kind.current, .partial, .pathOnly, .newer, .sameAge, .unknown, .missing,
                             .symlink, .hardLink, .oversized, .empty] {
                    try client("org.example.\(kind)", kind)
                }
                try client("org.example.Editor/nested", .legacy)
                let writableDir = try client("org.example.Writable", .legacy)
                let writableFile = try client("org.example.WritableFile", .legacy).appendingPathComponent(filename)
                try fm.setAttributes([.posixPermissions: 0o770], ofItemAtPath: writableDir.path)
                try fm.setAttributes([.posixPermissions: 0o666], ofItemAtPath: writableFile.path)
                let outside = home.appendingPathComponent("outside", isDirectory: true)
                try fm.createDirectory(at: outside, withIntermediateDirectories: false)
                try write(.legacy, in: outside, fallback: legacy)
                try fm.createSymbolicLink(at: root.appendingPathComponent("org.example.Link"), withDestinationURL: outside)
                try fm.copyItem(at: outside.appendingPathComponent(filename),
                                to: root.appendingPathComponent("talagent/" + filename + ".backup"))

                var kept = try snapshot(home)
                let stale = main == .current ? ["com.apple.MenuBarAgent", "talagent", "org.example.Editor"] : []
                for name in stale {
                    let removed = kept.removeValue(forKey: "Caches/\(name)/" + filename)
                    precondition(removed != nil)
                }
                let count = KeyboardIndex.repairClients(root: root, inputURL: input)
                let after = try snapshot(home)
                precondition(count == stale.count && after == kept, "Client repair with main=\(main) removed \(count)")
                let repeated = KeyboardIndex.repairClients(root: root, inputURL: input)
                let final = try snapshot(home)
                precondition(repeated == 0 && final == kept, "Client repair must be idempotent")
                return
            }
            let before = try snapshot(home)
            let result = KeyboardIndex.repair(root: root, inputURL: input, settingsRunning: running)
            let label = "main=\(main), settings=\(settings), running=\(running)"
            if let expected { precondition(result == expected, "\(label): expected \(expected), got \(result)") }
            else { precondition(result == .unchanged || result == .unavailable, label) }
            let after = try snapshot(home)
            if result == .refreshed {
                let stale = "Caches/com.apple.Keyboard-Settings.extension/" + filename
                precondition(before[stale] != nil && after[stale] == nil, label)
                for (path, record) in before where path != stale { precondition(after[path] == record, path) }
                let again = KeyboardIndex.repair(root: root, inputURL: input, settingsRunning: false)
                let final = try snapshot(home)
                precondition(again == .unchanged && final == after, "Repair must be idempotent")
            } else {
                precondition(before == after, label)
            }
        }

        try run(expected: .refreshed)
        try run(settings: .apple, expected: .refreshed)
        try run(running: true, expected: .deferred)
        try run(main: .legacy)
        try run(settings: .current)
        try run(settings: .newer)
        for kind in [Kind.partial, .unknown, .missing, .symlink, .hardLink, .oversized, .empty] {
            try run(main: kind)
            try run(settings: kind)
        }
        print("PASS • keyboard index repair, deferred settings, unchanged files and unsafe inputs")
        for main in [Kind.current, .missing, .partial, .missingMode, .unknown, .symlink] {
            try run(main: main, clients: true)
        }
        print("PASS • stale client indexes only, preserved Settings, main index, siblings and untrusted files")
    }

    static func testMigration(_ root: URL) throws {
        let fm = FileManager.default
        let source = root.appendingPathComponent("legacy", isDirectory: true)
        let destination = root.appendingPathComponent("target", isDirectory: true)
        let file = "data.txt"
        let raw = Data("fixture".utf8)
        let prior = Data("my local edits".utf8)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try raw.write(to: source.appendingPathComponent(file))
        try raw.write(to: source.appendingPathComponent("unrelated.txt"))
        try fm.createSymbolicLink(at: source.appendingPathComponent("exclude-phrases.txt"),
                                  withDestinationURL: source.appendingPathComponent(file))
        try BundledInput.seedPhrases(from: source, into: destination)
        let files = try fm.contentsOfDirectory(atPath: destination.path)
        precondition(files == [file])
        let added = try Data(contentsOf: destination.appendingPathComponent(file))
        precondition(added == raw)
        try prior.write(to: destination.appendingPathComponent(file))
        try BundledInput.seedPhrases(from: source, into: destination)
        let kept = try Data(contentsOf: destination.appendingPathComponent(file))
        let original = try Data(contentsOf: source.appendingPathComponent(file))
        precondition(kept == prior && original == raw)
        let old = "test.KanaBopoA." + UUID().uuidString
        let new = "test.KanaBopoA." + UUID().uuidString
        defer {
            for name in [old, new] { UserDefaults.standard.removePersistentDomain(forName: name) }
        }
        let from = UserDefaults(suiteName: old)!
        let to = UserDefaults(suiteName: new)!
        from.set(3, forKey: "KeyboardLayout")
        from.set(true, forKey: "AddPhraseHookEnabled")
        from.set("/private/custom", forKey: "CustomUserPhraseLocation")
        from.set(true, forKey: "ChineseConversionEnabled")
        to.set(false, forKey: "ChineseConversionEnabled")
        try BundledInput.seedSettings(from: old, into: new)
        precondition(to.integer(forKey: "KeyboardLayout") == 3)
        precondition(!to.bool(forKey: "ChineseConversionEnabled") && from.bool(forKey: "ChineseConversionEnabled"))
        precondition(to.object(forKey: "AddPhraseHookEnabled") == nil && to.object(forKey: "CustomUserPhraseLocation") == nil)
        try fm.removeItem(at: source)
        try fm.removeItem(at: destination)
        print("PASS • import only regular phrase files, keep local edits, ignore hooks and custom paths")
    }
}
