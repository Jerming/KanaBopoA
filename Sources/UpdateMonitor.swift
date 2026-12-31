import Foundation

/// Checks release metadata only. Downloading or presenting an alert belongs to AppUpdater.
@MainActor
final class UpdateMonitor {
    private enum Key {
        static let enabled = "autoCheckUpdates"
        static let available = "availableUpdateVersion"
        static let current = "checkedCurrentVersion"
        static let next = "nextUpdateCheck"
    }
    private static let day: TimeInterval = 24 * 60 * 60
    private static let retry: TimeInterval = 60 * 60

    private let model: AppModel
    private let currentVersion: MiniVersion?
    private let clock: () -> Date
    private let fetch: @MainActor () async throws -> MiniRelease?
    private let startupDelay: TimeInterval
    private var running = false
    private var timer: Task<Void, Never>?

    private struct Flight {
        let id: UUID
        let task: Task<MiniRelease?, Error>
        var manual: Bool
        var canPublish = true
    }
    private var flight: Flight?

    init(model: AppModel,
         currentVersion: MiniVersion? = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String).flatMap(MiniVersion.init),
         clock: @escaping () -> Date = Date.init,
         fetch: @escaping @MainActor () async throws -> MiniRelease? = { try await MiniFeed.latest() },
         startupDelay: TimeInterval = 15) {
        self.model = model
        self.currentVersion = currentVersion
        self.clock = clock
        self.fetch = fetch
        self.startupDelay = startupDelay
    }

    deinit {
        timer?.cancel()
        flight?.task.cancel()
    }

    func start() {
        guard !running else { return }
        running = true
        let storage = model.storage
        storage.set(model.autoCheckUpdates, forKey: Key.enabled)
        let cached = (storage.object(forKey: Key.available) as? String).flatMap(MiniVersion.init)
        let checked = (storage.object(forKey: Key.current) as? String).flatMap(MiniVersion.init)
        if let currentVersion, let cached, cached > currentVersion {
            publish(available: cached.description, current: false)
        } else {
            publish(available: nil, current: currentVersion != nil && currentVersion == checked)
        }
        schedule(minimumDelay: startupDelay)
    }

    func stop() {
        running = false
        timer?.cancel()
        timer = nil
        flight?.task.cancel()
        flight = nil
    }

    func didWake() {
        schedule()
    }

    func setEnabled(_ enabled: Bool) {
        model.autoCheckUpdates = enabled
        model.storage.set(enabled, forKey: Key.enabled)
        if enabled {
            synchronize()
        } else {
            // A manual caller may still need the response, but this older request
            // must not restore a cleared menu item, even if re-enabled meanwhile.
            if flight?.manual == true {
                flight?.canPublish = false
            } else {
                flight?.task.cancel()
                flight = nil
            }
            publish(available: nil, current: false)
        }
        schedule(minimumDelay: startupDelay)
    }

    func checkNow() async throws -> MiniRelease? {
        try Task.checkCancellation()
        let result = try await begin(manual: true).value
        try Task.checkCancellation()
        return result
    }

    private func schedule(minimumDelay: TimeInterval = 0) {
        timer?.cancel()
        timer = nil
        guard running, model.autoCheckUpdates, currentVersion != nil, flight == nil else { return }
        let next = model.storage.object(forKey: Key.next) as? Date
        let remaining = next?.timeIntervalSince(clock()) ?? 0
        // An invalid deadline or a clock moved backwards must not suspend checks indefinitely.
        let delay = max(minimumDelay, remaining.isFinite && remaining <= Self.day ? remaining : 0)
        timer = Task { @MainActor [weak self] in
            if delay > 0 {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            guard let self, !Task.isCancelled, self.running, self.model.autoCheckUpdates else { return }
            self.timer = nil
            _ = self.begin(manual: false)
        }
    }

    private func begin(manual: Bool) -> Task<MiniRelease?, Error> {
        if let flight {
            if manual { self.flight?.manual = true }
            return flight.task
        }
        timer?.cancel()
        timer = nil
        let id = UUID()
        let task = Task<MiniRelease?, Error> { @MainActor [weak self, currentVersion, fetch] in
            do {
                try Task.checkCancellation()
                guard let currentVersion else { throw CocoaError(.fileReadCorruptFile) }
                let release = try await fetch()
                try Task.checkCancellation()
                let update = release.flatMap { $0.version > currentVersion ? $0 : nil }
                self?.finish(id, available: update?.version.description, confirmed: release != nil)
                return update
            } catch {
                self?.finish(id, available: nil, confirmed: false)
                throw error
            }
        }
        flight = Flight(id: id, task: task, manual: manual)
        return task
    }

    private func finish(_ id: UUID, available: String?, confirmed: Bool) {
        guard let flight, flight.id == id else { return }
        self.flight = nil
        if flight.canPublish {
            let due = clock().addingTimeInterval(confirmed ? Self.day : Self.retry)
            model.storage.set(due, forKey: Key.next)
            // A missing or unreachable feed cannot prove that the app is current.
            publish(available: confirmed ? available : model.availableUpdateVersion,
                    current: confirmed && available == nil)
        }
        schedule(minimumDelay: flight.canPublish ? 0 : startupDelay)
    }

    private func publish(available: String?, current: Bool) {
        let version = current ? currentVersion?.description : nil
        model.storage.set(available, forKey: Key.available)
        model.storage.set(version, forKey: Key.current)
        synchronize()
        if !current { model.isUpToDate = false }
        model.availableUpdateVersion = available
        if current { model.isUpToDate = true }
    }

    private func synchronize() {
        model.storage.synchronize()
        if model.storage === UserDefaults.standard {
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        }
    }
}
