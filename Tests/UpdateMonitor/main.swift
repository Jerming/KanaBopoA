import Foundation

@MainActor
private final class Feed {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var requests = 0
    var offline = false
    var version: String? = "2.1"
    var block = false
    var pending: CheckedContinuation<Void, Never>?

    func fetch() async throws -> MiniRelease? {
        requests += 1
        let requested = version
        if block {
            await withCheckedContinuation { pending = $0 }
        }
        if offline { throw URLError(.notConnectedToInternet) }
        guard let requested else { return nil }
        return MiniRelease(version: MiniVersion(requested)!, url: URL(string: "https://example.invalid/test.dmg")!,
                           digest: String(repeating: "1", count: 64), size: 1)
    }

    func resume() {
        block = false
        let continuation = pending
        pending = nil
        continuation!.resume()
    }
}

@MainActor
private func eventually(_ condition: () -> Bool, line: UInt = #line) async throws {
    for _ in 0..<200 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    preconditionFailure("Timed out at line \(line)")
}

@MainActor
private func testMonitor() async throws {
    let domain = "local.KanaBopoA.UpdateMonitorTests." + UUID().uuidString
    let storage = UserDefaults(suiteName: domain)!
    defer {
        storage.removePersistentDomain(forName: domain)
        storage.synchronize()
    }
    let feed = Feed()
    let model = AppModel(storage: storage)
    func monitor(version: String = "2.0", delay: TimeInterval = 0) -> UpdateMonitor {
        UpdateMonitor(model: model, currentVersion: MiniVersion(version), clock: { feed.now },
                      fetch: { try await feed.fetch() }, startupDelay: delay)
    }
    func next() -> Date? { storage.object(forKey: "nextUpdateCheck") as? Date }
    func verify(_ available: String?, current: Bool = false) {
        precondition(model.availableUpdateVersion == available && model.isUpToDate == current)
        precondition(storage.string(forKey: "availableUpdateVersion") == available)
        precondition(storage.string(forKey: "checkedCurrentVersion") == (current ? "2.0" : nil))
    }

    precondition(model.autoCheckUpdates)
    for invalid in ["malformed", "2.0.0", "1.9", 3.5] as [Any] {
        storage.set(invalid, forKey: "availableUpdateVersion")
        storage.set("1.9", forKey: "checkedCurrentVersion")
        let delayed = monitor(delay: 15)
        delayed.start()
        verify(nil)
        try await Task.sleep(for: .milliseconds(5))
        delayed.stop()
    }
    precondition(feed.requests == 0)

    let initial = monitor()
    initial.start()
    initial.start()
    try await eventually { model.availableUpdateVersion != nil }
    verify("2.1")
    precondition(next() == feed.now.addingTimeInterval(86_400))
    initial.stop()

    let active = monitor()
    defer { active.stop() }
    active.start()
    verify("2.1")
    feed.now.addTimeInterval(86_399)
    active.didWake()
    try await Task.sleep(for: .milliseconds(10))
    precondition(feed.requests == 1)
    feed.offline = true
    feed.now.addTimeInterval(1)
    active.didWake()
    active.didWake()
    try await eventually { next() == feed.now.addingTimeInterval(3600) }
    verify("2.1")
    precondition(feed.requests == 2)
    print("PASS • startup delay, cache validation, daily checks, persisted deadline and offline retry")

    feed.offline = false
    feed.block = true
    feed.now.addTimeInterval(3600)
    active.didWake()
    try await eventually { feed.pending != nil }
    let manual = Task { try await active.checkNow() }
    try await Task.sleep(for: .milliseconds(10))
    feed.resume()
    let shared = try await manual.value
    precondition(shared?.version.description == "2.1" && feed.requests == 3)
    active.stop()

    let upgraded = monitor(version: "2.1")
    upgraded.start()
    verify(nil)
    upgraded.stop()
    active.start()
    feed.version = "2.0.0"
    let same = try await active.checkNow()
    precondition(same == nil)
    verify(nil, current: true)
    active.stop()
    model.isUpToDate = false
    active.start()
    verify(nil, current: true)
    feed.offline = true
    do {
        _ = try await active.checkNow()
        preconditionFailure("Manual checks must report connection errors")
    } catch let error as URLError { precondition(error.code == .notConnectedToInternet) }
    verify(nil)
    feed.offline = false
    feed.version = "1.9"
    _ = try await active.checkNow()
    verify(nil, current: true)
    feed.version = nil
    _ = try await active.checkNow()
    verify(nil)
    print("PASS • shared requests, installed version changes, confirmed current, failure and empty feed")

    feed.version = "2.2"
    _ = try await active.checkNow()
    verify("2.2")
    feed.block = true
    feed.now.addTimeInterval(86_400)
    active.didWake()
    try await eventually { feed.pending != nil }
    active.setEnabled(false)
    verify(nil)
    precondition(!storage.bool(forKey: "autoCheckUpdates"))
    let prior = feed.requests
    feed.resume()
    feed.now.addTimeInterval(86_400)
    active.didWake()
    try await Task.sleep(for: .milliseconds(10))
    precondition(feed.requests == prior)
    verify(nil)
    feed.version = "2.0"
    _ = try await active.checkNow()
    verify(nil, current: true)
    feed.version = "2.3"
    let update = try await active.checkNow()
    precondition(update?.version.description == "2.3")
    verify("2.3")
    active.setEnabled(true)
    feed.block = true
    let late = Task { try await active.checkNow() }
    try await eventually { feed.pending != nil }
    active.setEnabled(false)
    active.setEnabled(true)
    feed.resume()
    let response = try await late.value
    precondition(response?.version.description == "2.3")
    verify(nil)

    feed.block = true
    feed.now.addTimeInterval(86_400)
    active.didWake()
    try await eventually { feed.pending != nil }
    active.stop()
    feed.resume()
    try await Task.sleep(for: .milliseconds(10))
    precondition(next() == feed.now)
    print("PASS • opt-out, ignored late results, manual checks while disabled, stop and cancellation")
}

try await testMonitor()
