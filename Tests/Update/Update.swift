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
}
