import Foundation
import UserNotifications

/// An outstanding release is one reminder per local calendar day, even across
/// restarts, repeated checks, or a second release on the same day.
@MainActor
final class UpdateReminders {
    nonisolated static let identifier = "local.jerming.TypeSwitchMini.available"
    private static let last = "lastUpdateReminderDate"

    struct Delivery {
        let authorized: () async -> Bool
        let send: (String) async throws -> Void
        let clear: () -> Void

        static let system = Delivery(
            authorized: {
                let center = UNUserNotificationCenter.current()
                switch await center.notificationSettings().authorizationStatus {
                case .notDetermined:
                    return (try? await center.requestAuthorization(options: [.alert])) ?? false
                case .authorized, .provisional: return true
                default: return false
                }
            },
            send: { version in
                let content = UNMutableNotificationContent()
                content.title = "小古注音有新版本"
                content.body = "已推出 " + version + "，點此查看更新。"
                let request = UNNotificationRequest(identifier: UpdateReminders.identifier, content: content, trigger: nil)
                try await UNUserNotificationCenter.current().add(request)
            },
            clear: {
                let center = UNUserNotificationCenter.current()
                center.removeDeliveredNotifications(withIdentifiers: [UpdateReminders.identifier])
                center.removePendingNotificationRequests(withIdentifiers: [UpdateReminders.identifier])
            })
    }

    private let model: AppModel
    private let delivery: Delivery
    private let clock: () -> Date
    private var timer: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var stopped = false

    init(model: AppModel, delivery: Delivery = .system, clock: @escaping () -> Date = Date.init) {
        self.model = model
        self.delivery = delivery
        self.clock = clock
    }

    private var version: String? {
        guard model.autoCheckUpdates, model.updateNotifications else { return nil }
        return model.availableUpdateVersion
    }

    func stop() {
        stopped = true
        timer?.cancel()
        sending?.cancel()
    }

    func refresh() {
        guard !stopped else { return }
        timer?.cancel()
        timer = nil
        guard version != nil else {
            delivery.clear()
            return
        }
        guard sending == nil else { return }
        let now = clock()
        if let last = model.storage.object(forKey: Self.last) as? Date,
           Calendar.current.isDate(last, inSameDayAs: now),
           let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: last) {
            schedule(after: max(60, tomorrow.timeIntervalSince(now)))
            return
        }
        sending = Task { [weak self] in
            guard let self else { return }
            let allowed = await delivery.authorized()
            guard allowed, let target = version, !Task.isCancelled else {
                sending = nil
                if !stopped && version != nil { schedule(after: 86400) }
                return
            }
            do {
                try await delivery.send(target)
                model.storage.set(clock(), forKey: Self.last)
                model.storage.synchronize()
                sending = nil
                refresh()
            } catch {
                sending = nil
                if !stopped && version != nil { schedule(after: 3600) }
            }
        }
    }

    private func schedule(after interval: TimeInterval) {
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(interval), tolerance: .seconds(30)) }
            catch { return }
            self?.refresh()
        }
    }
}
