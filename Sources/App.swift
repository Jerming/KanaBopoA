import AppKit

#if !TESTS
    @main
#endif
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let showNotification = Notification.Name("com.jerming.KanaBopoA.present")
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let id = Bundle.main.bundleIdentifier,
            NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
                $0.processIdentifier != getpid() && !$0.isTerminated
            })
        {
            DistributedNotificationCenter.default().postNotificationName(
                showNotification, object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    private(set) var model = AppModel()
    private(set) var hud: HUD!
    private(set) var settings: SettingsWindow?
    private(set) var tray: NSStatusItem?
    private var started = false
    private var initialLaunch = true
    func applicationDidFinishLaunching(_ notification: Notification) {
        configure(model)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openPreferences),
            name: Self.showNotification, object: nil, suspensionBehavior: .deliverImmediately)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.initialLaunch = false }
    }
    func configure(_ model: AppModel, testing: Bool = false) {
        self.model = model
        hud = HUD(model)
        model.onInfo = { [weak self] in self?.onInfo() }
        model.onAppearance = { [weak self] in
            self?.hud.layout()
            self?.syncTray()
        }
        model.onIntegrationSettings = { [weak self] in self?.openIntegration() }
        model.onCenter = { [weak self] in self?.hud.resetPosition() }
        model.onFlash = { [weak self] text in self?.hud.flash(text) }
        hud.badge.onMenu = { [weak self] event in self?.pop(event) }
        model.start(test: testing)
        syncTray()
        hud.show()
        started = true
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if started && !initialLaunch { openPreferences() }
        return false
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard started else { return }
        model.inspectServices()
        model.engine.refresh()
    }
    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        model.stop()
        if let tray { NSStatusBar.system.removeStatusItem(tray) }
    }
    private func onInfo() {
        hud.update()
        tray?.button?.toolTip = "あㄅA 輸入切換 · " + model.info.accessibility
    }
    private func syncTray() {
        if model.prefs.tray && tray == nil {
            let bar = NSStatusBar.system.statusItem(withLength: 50)
            bar.autosaveName = "KanaBopoA"
            bar.button?.image = KeyArt.trayIcon()
            bar.button?.imagePosition = .imageOnly
            bar.button?.toolTip = "あㄅA 輸入切換 · " + model.info.accessibility
            bar.button?.setAccessibilityLabel("あㄅA 輸入切換")
            let menu = NSMenu()
            menu.delegate = self
            bar.menu = menu
            tray = bar
        } else if !model.prefs.tray, let item = tray {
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
        let lock = row("鎖定浮窗位置", #selector(lockPosition))
        lock.state = model.prefs.locked ? .on : .off
        _ = row("移回右上角", #selector(reset), "arrow.up.right")
        _ = row("設定…", #selector(openPreferences), "gearshape")
        _ = row("小麥繁簡與隱私政策…", #selector(openIntegration), "hand.raised")
        _ = row("使用說明與支援", #selector(openSupport), "questionmark.circle")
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
    @objc func openPreferences() {
        model.inspectServices()
        if settings == nil { settings = SettingsWindow(model) }
        settings?.present()
    }
}
