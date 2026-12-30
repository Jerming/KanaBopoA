import AppKit
import Darwin

#if !TESTS
    @main
#endif
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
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
    private(set) var tray: NSStatusItem?
    private var started = false
    private var initialLaunch = true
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
        if model.includesInput {
            if let prior = model.storage.string(forKey: BundledInput.installedBuildKey) {
                if prior != BundledInput.hostBuild, FileManager.default.fileExists(atPath: BundledInput.destination.path) {
                    installInput(interactive: false)
                }
            } else if !model.storage.bool(forKey: "inputSetupOffered") {
                model.storage.set(true, forKey: "inputSetupOffered")
                DispatchQueue.main.async { [weak self] in self?.openIntegration() }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openPreferences),
            name: Self.showNotification, object: nil, suspensionBehavior: .deliverImmediately)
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
            self?.syncTray()
            self?.hud.syncVisibility()
            self?.caret.syncPreferences()
        }
        model.onIntegrationSettings = { [weak self] in self?.openIntegration() }
        if !testing {
            model.onInstallInput = { [weak self] in self?.installInput(interactive: true) }
            model.onEngineSettings = { [weak self] in self?.showEngineSettings() }
        }
        model.onUpdate = { [weak self] in self?.checkForUpdates() }
        model.onCenter = { [weak self] in self?.hud.resetPosition() }
        model.onFlash = { [weak self] text in self?.hud.flash(text) }
        hud.badge.onMenu = { [weak self] event in self?.pop(event) }
        model.start(test: testing)
        syncTray()
        hud.show()
        if !testing { caret.start() }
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
        model.engine.refresh()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        (updater.installing || model.inputBusy) ? .terminateCancel : .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        guard started else { return }
        DistributedNotificationCenter.default().removeObserver(self)
        caret.stop()
        model.stop()
        if let tray { NSStatusBar.system.removeStatusItem(tray) }
    }
    private func onInfo() {
        hud.update()
        caret.inputChanged()
        tray?.button?.toolTip = "小古注音 · " + model.info.accessibility
    }
    private func syncTray() {
        // Keep a way to reopen settings even with both displays turned off.
        let needsTray = model.prefs.tray || !model.prefs.showHUD
        if needsTray && tray == nil {
            let bar = NSStatusBar.system.statusItem(withLength: 50)
            if model.storage === UserDefaults.standard { bar.autosaveName = "TypeSwitchMini" }
            bar.button?.image = KeyArt.trayIcon()
            bar.button?.imagePosition = .imageOnly
            bar.button?.toolTip = "小古注音 · " + model.info.accessibility
            bar.button?.setAccessibilityLabel("小古注音")
            let menu = NSMenu()
            menu.delegate = self
            bar.menu = menu
            tray = bar
        } else if !needsTray, let item = tray {
            NSStatusBar.system.removeStatusItem(item)
            tray = nil
        }
    }
    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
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
            row("注音進階設定…", #selector(showEngineSettings), "keyboard").isEnabled = !model.inputBusy
        } else {
            label(model.integrationStatus)
            _ = row("注音與繁簡…", #selector(openIntegration), "character.bubble")
        }
        menu.addItem(.separator())
        row("右上角浮窗", #selector(toggleHUD)).state = model.prefs.showHUD ? .on : .off
        row("文字游標提示", #selector(toggleCaret)).state = model.prefs.smartCaret ? .on : .off
        if model.prefs.smartCaret && !model.caretTrusted {
            _ = row("允許輔助使用…", #selector(authorizeCaret), "accessibility")
        }
        if model.prefs.showHUD {
            let lock = row("鎖定浮窗位置", #selector(lockPosition))
            lock.state = model.prefs.locked ? .on : .off
            _ = row("移回右上角", #selector(reset), "arrow.up.right")
        }
        menu.addItem(.separator())
        _ = row("小古注音設定…", #selector(openPreferences), "gearshape")
        _ = row("使用說明與支援", #selector(openSupport), "questionmark.circle")
        let update = row(model.updateStatus ?? "檢查更新…", #selector(checkForUpdates), "arrow.triangle.2.circlepath")
        update.isEnabled = model.updateStatus == nil && !model.inputBusy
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
        openPreferences()
        model.settingsPage = 2
    }
    private func installInput(interactive: Bool) {
        guard !model.inputBusy, model.updateStatus == nil else { return }
        model.inputBusy = true
        model.inputNotice = nil
        let host = Bundle.main.bundleURL
        Task { @MainActor in
            defer { model.inputBusy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try BundledInput.prepare(host: host, directory: BundledInput.folder, importing: interactive)
                }.value
                model.storage.set(BundledInput.hostBuild, forKey: BundledInput.installedBuildKey)
                if interactive {
                    BundledInput.enable()
                    for delay in [0, 150, 350, 800] {
                        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                        model.engine.refresh()
                        if model.engine.hasIntegrated { break }
                    }
                    if model.engine.hasIntegrated {
                        model.setIntegration(true)
                    } else {
                        model.inputNotice = "已安裝。請到「系統設定 → 鍵盤 → 輸入方式」加入「小古注音」。"
                    }
                }
                if result == .updated && !NSRunningApplication.runningApplications(
                    withBundleIdentifier: InputChoice.integratedDomain).isEmpty {
                    model.inputNotice = "注音已更新。下次登入會載入新版，不會中斷目前輸入。"
                }
            } catch {
                model.inputNotice = error.localizedDescription
                if !interactive { openIntegration() }
            }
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
    private enum EngineCommand: String { case userPhrases, excludedPhrases, reloadPhrases }
    @objc private func phraseCommand(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? EngineCommand { sendToEngine(action) }
    }
    @objc private func showEngineSettings() { sendToEngine(nil) }
    private func sendToEngine(_ command: EngineCommand?) {
        guard !model.inputBusy, model.onboard else { return }
        model.inputBusy = true
        Task { @MainActor in
            defer { model.inputBusy = false }
            do {
                let url = BundledInput.destination
                _ = try await Task.detached(priority: .userInitiated) { try BundledInput.verify(url) }.value
                if NSRunningApplication.runningApplications(withBundleIdentifier: InputChoice.integratedDomain)
                    .contains(where: { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }) {
                    DistributedNotificationCenter.default().postNotificationName(
                        Notification.Name(command == nil ? "com.jerming.KanaBopoA.engine.preferences"
                                                        : "com.jerming.KanaBopoA.engine.action"),
                        object: command?.rawValue, userInfo: nil, deliverImmediately: true)
                } else {
                    let config = NSWorkspace.OpenConfiguration()
                    config.arguments = command.map { ["--action", $0.rawValue] } ?? ["--preferences"]
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
                }
            } catch {
                model.inputNotice = error.localizedDescription
                openIntegration()
            }
        }
    }

    private lazy var updater = AppUpdater(model: model)
    @objc func checkForUpdates() {
        guard !model.inputBusy else { return }
        Task { @MainActor in await updater.check() }
    }
    @objc func openPreferences() {
        model.inspectServices()
        caret.refreshAccess()
        if settings == nil { settings = SettingsWindow(model) }
        settings?.present()
    }
}
