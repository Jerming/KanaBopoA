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
        print("PASS • automatic first launch, no repeat after removal, managed upgrade")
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
