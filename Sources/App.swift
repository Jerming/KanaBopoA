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
        updater.installing ? .terminateCancel : .terminateNow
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
        tray?.button?.toolTip = "あㄅA 輸入切換 · " + model.info.accessibility
    }
    private func syncTray() {
        // Keep a way to reopen settings even with both displays turned off.
        let needsTray = model.prefs.tray || !model.prefs.showHUD
        if needsTray && tray == nil {
            let bar = NSStatusBar.system.statusItem(withLength: 50)
            if model.storage === UserDefaults.standard { bar.autosaveName = "TypeSwitchMini" }
            bar.button?.image = KeyArt.trayIcon()
            bar.button?.imagePosition = .imageOnly
            bar.button?.toolTip = "あㄅA 輸入切換 · " + model.info.accessibility
            bar.button?.setAccessibilityLabel("あㄅA 輸入切換")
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
        label("あㄅA 輸入切換")
        for source in model.engine.sources {
            let info = BadgeInfo(source, model.info.simplified)
            let repeated = model.engine.sources.filter { $0.symbol == source.symbol }.count > 1
            let item = row(
                info.letter + "    " + (repeated ? source.name : info.name), #selector(selectSource(_:)))
            item.representedObject = source.id
            item.state = source.id == model.engine.current?.id ? .on : .off
        }
        if model.engine.sources.isEmpty { _ = row("沒有可用的輸入來源", nil) }
        menu.addItem(.separator())
        label(model.integrationStatus)
        if model.prefs.directKeys {
            _ = row(model.keyNotice ?? model.shortcutSummary, nil)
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
        _ = row("設定…", #selector(openPreferences), "gearshape")
        _ = row("小麥繁簡與隱私政策…", #selector(openIntegration), "hand.raised")
        _ = row("使用說明與支援", #selector(openSupport), "questionmark.circle")
        let update = row(model.updateStatus ?? "檢查更新…", #selector(checkForUpdates), "arrow.triangle.2.circlepath")
        update.isEnabled = model.updateStatus == nil
        menu.addItem(.separator())
        _ = row("結束 あㄅA 輸入切換", #selector(quit), "power")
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
    private lazy var updater = AppUpdater(model: model)
    @objc func checkForUpdates() {
        Task { @MainActor in await updater.check() }
    }
    @objc func openPreferences() {
        model.inspectServices()
        caret.refreshAccess()
        if settings == nil { settings = SettingsWindow(model) }
        settings?.present()
    }
}
