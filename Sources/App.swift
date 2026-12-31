import AppKit
import UserNotifications
import Carbon
import Darwin
import OSLog

#if !TESTS
    @main
#endif
@preconcurrency @MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static let showNotification = Notification.Name("local.jerming.TypeSwitchMini.present")
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        if let id = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter {
                $0.processIdentifier != getpid() && !$0.isTerminated
            }
            let args = CommandLine.arguments
            if let i = args.firstIndex(of: AppUpdater.previousPID), args.indices.contains(i + 1),
                let pid = pid_t(args[i + 1]), let previous = others.first(where: { $0.processIdentifier == pid }) {
                delegate.previous = previous
            } else if !others.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    showNotification, object: nil, userInfo: nil, deliverImmediately: true)
                return
            }
        }
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    private(set) var model = AppModel()
    private(set) var hud: HUD!
    private(set) var caret: SmartCaret!
    private(set) var settings: SettingsWindow?
    private var layoutRecovery: LayoutRecovery?
    private var started = false
    private lazy var monitor = UpdateMonitor(model: model)
    private lazy var reminders = UpdateReminders(model: model)
    private var updateIndicator: NSStatusItem?
    private var pendingUpdateClick = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }
    private var initialLaunch = true
    private var sourceCheck: Task<Void, Never>?
    private var triedAutomaticRepair = false
    private enum Setup { case enable, upgrade, repair }
    private var previous: NSRunningApplication?
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Let the previous instance release its menu and hotkeys before taking over.
        guard let previous, !previous.isTerminated else { startApp(); return }
        let deadline = ContinuousClock.now + .seconds(12)
        Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] timer in
            // Launch Services can leave the original NSRunningApplication
            // marked alive after a bundle swap. Signal zero only tests existence.
            if previous.isTerminated || (Darwin.kill(previous.processIdentifier, 0) < 0 && errno == ESRCH) {
                timer.invalidate()
                self?.startApp()
            } else if ContinuousClock.now >= deadline {
                timer.invalidate()
                NSApp.terminate(nil)
            }
        }
    }
    private func startApp() {
        previous = nil
        configure(model)
        model.onAutoCheck = { [weak self] enabled in self?.monitor.setEnabled(enabled) }
        model.onReleaseChanged = { [weak self] in self?.refreshUpdateIndicator() }
        monitor.start()
        refreshUpdateIndicator()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wakeUpdates), name: NSWorkspace.didWakeNotification, object: nil)
        if model.includesInput {
            let prior = model.storage.string(forKey: BundledInput.installedBuildKey)
            let present = FileManager.default.fileExists(atPath: BundledInput.destination.path)
            let offered = model.storage.bool(forKey: "inputSetupOffered")
            let resume = present && !model.onboard && model.storage.bool(forKey: BundledInput.waitingForIndex)
            if !resume { model.storage.removeObject(forKey: BundledInput.waitingForIndex) }
            switch BundledInput.action(prior: prior, build: BundledInput.hostBuild, present: present, offered: offered) {
            case .install:
                model.storage.set(true, forKey: "inputSetupOffered")
                installInput(.enable)
            case .update:
                let incomplete = BundledInput.needsActivation(prior: prior, enabled: model.onboard,
                    awaiting: model.storage.bool(forKey: BundledInput.awaitingActivation))
                installInput(resume || incomplete ? .enable : .upgrade)
            case .none:
                if resume { installInput(.enable) }
                else { scheduleSourceCheck() }
            }
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(checkSources(_:)), name: NSWorkspace.didWakeNotification, object: nil)
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(checkSources(_:)),
                name: Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
                object: nil, suspensionBehavior: .coalesce)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openPreferences),
            name: Self.showNotification, object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(fromSystemMenu(_:)), name: Self.switcherCommand,
            object: nil, suspensionBehavior: .deliverImmediately)
        if pendingUpdateClick { checkForUpdates() }
        if CommandLine.arguments.dropFirst().first == "--settings" { openPreferences() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.initialLaunch = false }
    }
    func configure(_ model: AppModel, testing: Bool = false, caretEnvironment: SmartCaret.Environment = .init()) {
        self.model = model
        hud = HUD(model)
        caret = SmartCaret(model, environment: caretEnvironment)
        model.onCaretAccess = { [weak self] in self?.caret.requestAccess() }
        model.onDirectSelection = { [weak self] in self?.caret.sourceSelected() }
        model.onInfo = { [weak self] in self?.onInfo() }
        model.onAppearance = { [weak self] in
            self?.hud.layout()
            self?.hud.syncVisibility()
            self?.caret.syncPreferences()
            self?.layoutRecovery?.refresh()
        }
        model.onIntegrationSettings = { [weak self] in self?.openIntegration() }
        if !testing {
            model.onInstallInput = { [weak self] in
                guard let self else { return }
                self.installInput(self.model.onboard ? .repair : .enable)
            }
            model.onSourceCheck = { [weak self] in self?.scheduleSourceCheck() }
            model.onEngineCommand = { [weak self] command in self?.sendToEngine(command) }
        }
        model.onUpdate = { [weak self] in self?.checkForUpdates() }
        model.onCenter = { [weak self] in self?.hud.resetPosition() }
        model.onFlash = { [weak self] text in self?.hud.flash(text) }
        hud.badge.onMenu = { [weak self] event in self?.pop(event) }
        model.start(test: testing)
        hud.show()
        if !testing {
            caret.start()
            if model.prefs.fixLayout {
                // Startup capability only. Never log the field, application or user input.
                let access = RecoveryAccess.current
                Logger(subsystem: "local.jerming.TypeSwitchMini", category: "InputAccess")
                    .notice("Layout replacement capability: \(access.rawValue, privacy: .public)")
            }
            layoutRecovery = LayoutRecovery(model)
            layoutRecovery?.refresh()
        }
        started = true
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if started && !initialLaunch { openPreferences() }
        return false
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard started else { return }
        model.inspectServices()
        caret.refreshAccess()
        layoutRecovery?.refresh()
        model.engine.refresh()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        (updater.installing || model.inputBusy) ? .terminateCancel : .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        guard started else { return }
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        sourceCheck?.cancel()
        monitor.stop()
        reminders.stop()
        if let updateIndicator { NSStatusBar.system.removeStatusItem(updateIndicator) }
        layoutRecovery?.stop()
        caret.stop()
        model.stop()
    }
    private func onInfo() {
        hud.update()
        caret.inputChanged()
        layoutRecovery?.refresh()
    }

    static let switcherCommand = Notification.Name("com.jerming.KanaBopoA.switcher.action")

    // IMK hosts the macOS menu. No menu bar item or coordinates are needed here.
    @objc func fromSystemMenu(_ note: Notification) {
        guard model.onboard, note.name == Self.switcherCommand, note.userInfo?.isEmpty != false,
            let command = note.object as? String else { return }
        switch command {
        case "hud": toggleHUD()
        case "caret": toggleCaret()
        case "lock": lockPosition()
        case "reset": reset()
        case "update": checkForUpdates()
        default: return
        }
    }

    func fill(_ menu: NSMenu) {
        model.engine.refresh()
        menu.removeAllItems()
        menu.autoenablesItems = false
        func row(_ title: String, _ action: Selector?, _ icon: String? = nil) -> NSMenuItem {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
            it.isEnabled = action != nil
            it.target = self
            if let icon { it.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
            menu.addItem(it)
            return it
        }
        func label(_ title: String) {
            let header = NSMenuItem.sectionHeader(title: title)
            menu.addItem(header)
        }
        label("小古注音")
        let sources = model.engine.menuSources
        for source in sources {
            let info = BadgeInfo(source, model.info.simplified)
            let repeated = sources.filter { $0.symbol == source.symbol }.count > 1
            let item = row(
                info.letter + "    " + (repeated ? source.name : info.name), #selector(selectSource(_:)))
            item.representedObject = source.id
            item.state = source.id == model.engine.menuSelectionID ? .on : .off
        }
        if sources.isEmpty { _ = row("沒有可用的輸入來源", nil) }
        menu.addItem(.separator())
        if model.prefs.directKeys {
            _ = row(model.keyNotice ?? model.shortcutSummary, nil)
        }
        if model.onboard {
            let simplified = row("輸出簡體中文", #selector(toggleChinese))
            simplified.state = model.info.simplified == true ? .on : .off
            simplified.isEnabled = model.engine.canDirectConversion
            row("使用半形標點符號", #selector(toggleHalf)).state = InputEngine.enabled(.halfWidth) ? .on : .off
            row("聯想詞", #selector(toggleAssociated)).state = InputEngine.enabled(.associated) ? .on : .off
            let group = row("使用者詞彙", nil)
            let phrases = NSMenu(title: group.title)
            phrases.autoenablesItems = false
            for (title, action) in [("編輯使用者詞彙…", EngineCommand.userPhrases),
                                    ("編輯要排除的詞彙…", .excludedPhrases),
                                    ("重新載入使用者詞彙", .reloadPhrases)] {
                let item = phrases.addItem(withTitle: title, action: #selector(phraseCommand(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = action
            }
            group.submenu = phrases
            group.isEnabled = !model.inputBusy
        } else {
            label(model.integrationStatus)
        }
        menu.addItem(.separator())
        row("右上角浮窗", #selector(toggleHUD)).state = model.prefs.showHUD ? .on : .off
        row("文字游標提示", #selector(toggleCaret)).state = model.prefs.smartCaret ? .on : .off
        if model.prefs.smartCaret && !model.caretTrusted {
            _ = row("其他輸入法的游標權限…", #selector(authorizeCaret), "accessibility")
        }
        if model.prefs.showHUD {
            let lock = row("鎖定浮窗位置", #selector(lockPosition))
            lock.state = model.prefs.locked ? .on : .off
            _ = row("移回右上角", #selector(reset), "arrow.up.right")
        }
        menu.addItem(.separator())
        _ = row("小古注音設定…", #selector(openPreferences), "gearshape")
        if model.onboard {
            row("關於小古注音…", #selector(showAbout), "info.circle").isEnabled = !model.inputBusy
        }
        _ = row("使用說明與支援", #selector(openSupport), "questionmark.circle")
        let update = row(model.updateLabel, #selector(checkForUpdates), model.updateIcon)
        update.isEnabled = model.updateStatus == nil && !model.inputBusy && !model.awaitingConsent
        menu.addItem(.separator())
        _ = row("結束 小古注音", #selector(quit), "power")
    }
    func pop(_ event: NSEvent) {
        let menu = NSMenu()
        fill(menu)
        NSMenu.popUpContextMenu(menu, with: event, for: hud.badge)
    }
    @objc func selectSource(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        DispatchQueue.main.async { [weak self] in self?.model.select(id) }
    }
    @objc private func lockPosition() { model.prefs.locked.toggle() }
    @objc private func toggleHUD() { model.prefs.showHUD.toggle() }
    @objc private func toggleCaret() { model.prefs.smartCaret.toggle() }
    @objc private func authorizeCaret() { model.openCaretAccess() }
    @objc private func reset() { hud.resetPosition() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func openSupport() {
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "docs") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc func openIntegration() {
        model.settingsPage = .general
        openPreferences()
    }
    @objc private func checkSources(_ note: Notification) { scheduleSourceCheck() }

    // Recheck at launch, wake, changes to the enabled list and failed switches.
    // A removed source is a user choice. Only maintain the signed copy we manage.
    private func scheduleSourceCheck() {
        guard model.includesInput, !model.inputBusy, !model.awaitingConsent,
              model.storage.string(forKey: BundledInput.installedBuildKey) == BundledInput.hostBuild,
              !triedAutomaticRepair, sourceCheck == nil else { return }
        sourceCheck = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { sourceCheck = nil }
            do {
                try await Task.sleep(for: .seconds(1))
                guard try await BundledInput.needsRepair(read: {
                    BundledInput.availability(in: self.model.engine)
                }) else { return }
                guard !model.inputBusy, !model.awaitingConsent, model.updateStatus == nil,
                      !IsSecureEventInputEnabled() else { return }
                _ = try await Task.detached { try BundledInput.verify(BundledInput.destination) }.value
                try Task.checkCancellation()
                guard !model.inputBusy, !model.awaitingConsent, model.updateStatus == nil,
                      !IsSecureEventInputEnabled(), BundledInput.availability(in: self.model.engine) == .missing
                else { return }
                triedAutomaticRepair = true
                model.awaitingConsent = true
                defer { model.awaitingConsent = false }
                try await activateInput(.repair)
            } catch is CancellationError {
                return
            } catch {
                model.inputNotice = error.localizedDescription
            }
        }
    }

    private func installInput(_ setup: Setup) {
        guard !model.inputBusy, !model.awaitingConsent, model.updateStatus == nil else { return }
        model.inputBusy = true
        layoutRecovery?.refresh()
        model.inputNotice = nil
        let host = Bundle.main.bundleURL
        let wasEnabled = model.onboard
        Task { @MainActor in
            defer {
                model.inputBusy = false
                layoutRecovery?.refresh()
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try BundledInput.prepare(host: host, directory: BundledInput.folder, importing: false)
                }.value
                model.storage.set(BundledInput.hostBuild, forKey: BundledInput.installedBuildKey)
                // Only the bundle swap needs to block quitting.
                model.inputBusy = false
                if setup == .upgrade {
                    model.engine.refresh()
                    if wasEnabled && model.onboard {
                        // Refresh registration after replacing the signed bundle, without
                        // selecting it or asking a healthy installation for consent.
                        do { try BundledInput.register(refresh: true) }
                        catch { model.inputNotice = error.localizedDescription }
                    }
                    scheduleSourceCheck()
                } else {
                    model.awaitingConsent = true
                    defer { model.awaitingConsent = false }
                    try await activateInput(setup)
                }
                if result == .updated && model.inputNotice == nil && !NSRunningApplication.runningApplications(
                    withBundleIdentifier: InputChoice.integratedDomain).isEmpty {
                    model.inputNotice = "注音已更新。下次登入會載入新版，不會中斷目前輸入。"
                }
            } catch {
                model.inputNotice = error.localizedDescription
                if setup != .upgrade { openIntegration() }
            }
        }
    }

    @MainActor private func activateInput(_ setup: Setup) async throws {
        try BundledInput.register(refresh: setup == .repair)
        model.engine.refresh()
        if setup == .enable { model.storage.set(true, forKey: BundledInput.awaitingActivation) }
        // A live extension holds the old index in memory. Let it exit on its own.
        func keyboardOpen() -> Bool {
            NSRunningApplication.runningApplications(withBundleIdentifier: KeyboardIndex.settingsID)
                .contains { !$0.isTerminated }
        }
        while KeyboardIndex.check(settingsRunning: keyboardOpen()) == .deferred {
            if setup == .enable { model.storage.set(true, forKey: BundledInput.waitingForIndex) }
            model.inputNotice = "鍵盤清單尚未更新。關閉「系統設定」後，小古注音會自動繼續。"
            if setup == .enable { openIntegration() }
            while keyboardOpen() { try await Task.sleep(for: .seconds(1)) }
            model.engine.refresh()
            if setup == .repair && !model.onboard { model.inputNotice = nil; return }
        }
        model.storage.removeObject(forKey: BundledInput.waitingForIndex)
        model.inputNotice = setup == .repair ? "正在重新登記小古注音…" : "請在 macOS 的提示中允許啟用小古注音。"
        let ready = try await BundledInput.activate(request: BundledInput.requestParent,
            enableMode: BundledInput.enableModeIfApproved, ready: {
                BundledInput.availability(in: self.model.engine) == .available
            })
        guard ready, let standard = model.engine.sources.first(where: { $0.isIntegrated && !$0.isPlain }) else {
            model.inputNotice = "尚未確認小古注音可用。請檢查系統授權或在這裡重新啟用。"
            return
        }
        model.storage.removeObject(forKey: BundledInput.awaitingActivation)
        model.inputNotice = nil
        if setup == .repair {
            model.onFlash?("已重新登記小古注音")
            return
        }
        model.setIntegration(true)
        guard !IsSecureEventInputEnabled(), model.engine.current?.id != standard.id else { return }
        if model.engine.select(standard.id) { try await Task.sleep(for: .milliseconds(250)) }
        model.engine.refresh()
        guard model.engine.current?.id == standard.id else {
            throw BundledInput.Failure("macOS 尚未切換成功，請在可輸入文字的欄位按 Fn + 3。")
        }
    }

    @objc private func toggleChinese() { model.toggleConversion() }
    @objc private func toggleHalf() { changeOption(.halfWidth) }
    @objc private func toggleAssociated() { changeOption(.associated) }
    private func changeOption(_ option: InputEngine.EngineOption) {
        guard model.onboard, InputEngine.toggle(option) else {
            model.onFlash?("無法儲存注音設定")
            return
        }
    }
    @objc private func phraseCommand(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? EngineCommand { sendToEngine(action) }
    }
    @objc private func showAbout() { sendToEngine(.about) }
    private func sendToEngine(_ command: EngineCommand) {
        guard !model.inputBusy, model.onboard else { return }
        model.inputBusy = true
        layoutRecovery?.refresh()
        Task { @MainActor in
            defer {
                model.inputBusy = false
                layoutRecovery?.refresh()
            }
            do {
                let url = BundledInput.destination
                _ = try await Task.detached(priority: .userInitiated) { try BundledInput.verify(url) }.value
                if NSRunningApplication.runningApplications(withBundleIdentifier: InputChoice.integratedDomain)
                    .contains(where: { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }) {
                    DistributedNotificationCenter.default().postNotificationName(
                        Notification.Name("com.jerming.KanaBopoA.engine.action"),
                        object: command.rawValue, userInfo: nil, deliverImmediately: true)
                } else {
                    let config = NSWorkspace.OpenConfiguration()
                    config.arguments = ["--action", command.rawValue]
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
                }
            } catch {
                model.inputNotice = error.localizedDescription
                openIntegration()
            }
        }
    }

    @objc private func wakeUpdates() {
        monitor.didWake()
        reminders.refresh()
    }

    // Keep the normal menu bar clear. A download button appears only for a newer release.
    private func refreshUpdateIndicator() {
        reminders.refresh()
        guard let version = model.availableUpdateVersion else {
            if let updateIndicator { NSStatusBar.system.removeStatusItem(updateIndicator) }
            updateIndicator = nil
            return
        }
        if updateIndicator == nil {
            updateIndicator = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        }
        let button = updateIndicator?.button
        let label = "小古注音有新版本 " + version + "，點一下查看更新"
        button?.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: label)
        button?.toolTip = label
        button?.setAccessibilityLabel(label)
        button?.target = self
        button?.action = #selector(checkForUpdates)
    }

    private lazy var updater = AppUpdater(model: model, monitor: monitor)
    @objc func checkForUpdates() {
        guard !model.inputBusy, !model.awaitingConsent else { return }
        Task { @MainActor in await updater.check() }
    }
    @objc func openPreferences() {
        model.inspectServices()
        caret.refreshAccess()
        layoutRecovery?.refresh()
        if settings == nil { settings = SettingsWindow(model) }
        settings?.present()
    }
}


extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              response.notification.request.identifier == UpdateReminders.identifier else { return }
        await MainActor.run {
            // Never accept a URL or version from a notification. Re-check the official feed.
            if self.started { self.checkForUpdates() }
            else { self.pendingUpdateClick = true }
        }
    }
}
