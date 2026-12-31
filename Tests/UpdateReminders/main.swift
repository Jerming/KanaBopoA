import Foundation

@MainActor
func testDailyReminders() async throws {
    let suite = "test.xiaogu.reminders." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = AppModel(storage: prefs)
    var sent = [String]()
    var cleared = 0
    var allowed = true
    var checks = 0
    var today = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 11))!
    let fake = UpdateReminders.Delivery(
        authorized: { checks += 1; return allowed },
        send: { sent.append($0) },
        clear: { cleared += 1 })
    func start() -> UpdateReminders {
        UpdateReminders(model: model, delivery: fake, clock: { today })
    }
    var reminders = start()
    reminders.refresh()
    precondition(checks == 0 && sent.isEmpty)
    model.availableUpdateVersion = "4.0.2"
    reminders.refresh()
    reminders.refresh()
    try await Task.sleep(for: .milliseconds(20))
    precondition(sent == ["4.0.2"] && checks == 1)
    reminders.stop()
    reminders = start()
    today.addTimeInterval(300)
    model.availableUpdateVersion = "4.0.3"
    reminders.refresh()
    try await Task.sleep(for: .milliseconds(20))
    precondition(sent.count == 1 && checks == 1)
    today.addTimeInterval(86400)
    reminders.refresh()
    try await Task.sleep(for: .milliseconds(20))
    precondition(sent == ["4.0.2", "4.0.3"])
    today.addTimeInterval(86400)
    reminders.refresh()
    try await Task.sleep(for: .milliseconds(20))
    precondition(sent == ["4.0.2", "4.0.3", "4.0.3"])
    today.addTimeInterval(86400)
    model.updateNotifications = false
    reminders.refresh()
    precondition(model.availableUpdateVersion == "4.0.3" && cleared > 0)
    model.updateNotifications = true
    allowed = false
    reminders.refresh()
    try await Task.sleep(for: .milliseconds(20))
    precondition(sent.count == 3)
    model.availableUpdateVersion = nil
    allowed = true
    today.addTimeInterval(86400)
    reminders.refresh()
    try await Task.sleep(for: .milliseconds(20))
    precondition(sent.count == 3 && cleared >= 3)
    model.availableUpdateVersion = "4.1.0"
    reminders.refresh()
    model.availableUpdateVersion = nil
    reminders.refresh()
    try await Task.sleep(for: .milliseconds(20))
    precondition(sent.count == 3)
    reminders.stop()
    print("PASS • no reminders when current, one per local day across releases and restarts, next-day repeat, opt-out, denied permission and upgrade")
}
try await testDailyReminders()
