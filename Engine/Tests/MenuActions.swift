import Foundation

@main
enum MenuActionTest {
    @MainActor static func main() async throws {
        var status = InputCaretStatus()
        let now = ContinuousClock.now
        var events = [(point: CGPoint?, owner: pid_t)]()
        func publish(_ point: CGPoint?, owner: pid_t = 27, at ms: Int = 0) {
            status.publish(point, owner: owner, now: now + .milliseconds(ms)) {
                events.append(($0, $1))
            }
        }
        publish(nil)
        publish(nil)
        precondition(events.count == 1 && events[0].point == nil && events[0].owner == 27)
        precondition(status.retryDelay() == 0.20)
        precondition(status.retryDelay() == 0.35)
        precondition(status.retryDelay() == nil)
        let anchorPoint = CGPoint(x: -492, y: 243)
        publish(anchorPoint)
        precondition(events.count == 2 && events[1].point == CGPoint(x: -494, y: 243))
        precondition(status.retryDelay() == 0.20)
        for ms in 1..<900 { publish(anchorPoint, at: ms) }
        precondition(events.count == 2)
        precondition(status.retryDelay() == 0.20)
        publish(anchorPoint, at: 900)
        precondition(events.count == 3 && events[2].point == events[1].point)
        let moved = CGPoint(x: -480, y: 269)
        publish(moved, at: 901)
        precondition(events.count == 4 && events[3].point == CGPoint(x: -482, y: 269))
        publish(moved, owner: 42, at: 902)
        precondition(events.count == 5 && events[4].owner == 42 && events[4].point == events[3].point)
        publish(nil, owner: 42, at: 903)
        publish(nil, owner: 42, at: 3000)
        precondition(events.count == 6 && events[5].point == nil && events[5].owner == 42)
        precondition(status.retryDelay() == 0.20)
        let monitor = CGRect(x: -1280, y: 0, width: 1280, height: 800)
        let screens = [(frame: monitor, visible: monitor)]
        precondition(InputCaretGeometry.origin(.zero, screens: screens) == nil)
        let rect = CGRect(x: -8, y: 775, width: 1, height: 18)
        let origin = InputCaretGeometry.origin(rect, screens: screens)!
        precondition(monitor.contains(CGRect(origin: origin, size: InputCaretGeometry.size)))
        precondition(InputCaretGeometry.artwork == CGRect(x: 2, y: 0, width: 34, height: 30))
        precondition(InputCaretGeometry.panelSize == CGSize(width: 36, height: 35))
        let regular = CGRect(x: -500, y: 220, width: 1, height: 18)
        let anchor = InputCaretGeometry.origin(regular, screens: screens)!
        precondition(anchor == CGPoint(x: -492, y: 243))
        precondition(InputCaretGeometry.panelOrigin(anchor) == CGPoint(x: -494, y: 243))
        for x in [-1280, -500, -1] {
            for y in [0, 755, 756, 757, 781] {
                let insertion = CGRect(x: x, y: y, width: 1, height: 18)
                let point = InputCaretGeometry.origin(insertion, screens: screens)!
                let panel = CGRect(origin: InputCaretGeometry.panelOrigin(point),
                                   size: InputCaretGeometry.panelSize)
                precondition(monitor.insetBy(dx: 1, dy: 1).contains(panel))
            }
        }
        var offsets = [Int]()
        func position(_ index: Int, valid: Int?) -> CGPoint? {
            offsets.removeAll()
            return InputCaretGeometry.position(cursorIndex: index, screens: screens) { i in
                offsets.append(i)
                return i == valid ? rect : .zero
            }
        }
        precondition(position(0, valid: 0) == origin && offsets == [0])
        precondition(position(3, valid: 3) == origin && offsets == [3])
        precondition(position(3, valid: 0) == origin && offsets == [3, 0])
        precondition(position(NSNotFound, valid: 0) == origin && offsets == [0])
        precondition(position(0, valid: nil) == nil && offsets == [0])
        var reports = [pid_t]()
        let record: (CGPoint?, pid_t) -> Void = { point, owner in
            precondition(point == nil)
            reports.append(owner)
        }
        let first = InputCaret(frontmost: { 27 }, send: record)
        let second = InputCaret(frontmost: { 42 }, send: record)
        first.activate(nil)
        second.activate(nil)
        first.deactivate()
        first.refresh(cursorIndex: 1)
        second.deactivate()
        precondition(reports == [27, 42])
        var polling = InputCaretPolling()
        polling.observe(.milliseconds(49))
        precondition(polling.enabled)
        polling.observe(.milliseconds(50))
        precondition(!polling.enabled)
        polling.observe(.milliseconds(1))
        precondition(!polling.enabled)
        precondition(InputCaretPolling().enabled)
        var proxyLookups = 0
        first.activate { proxyLookups += 1; return nil }
        first.refresh(cursorIndex: 2)
        second.activate(nil)
        first.received(rect, cursorIndex: 2)
        first.deactivate()
        second.deactivate()
        precondition(proxyLookups == 0)
        precondition(reports == [27, 42, 42])
        print("PASS deferred client resolution, stale frame rejection and slow-query cutoff")
        print("PASS direct IMK insertion, inline index, zero fallback and stale controller shutdown")
        print("PASS IMK geometry, fallback transitions, bounded retries and heartbeat throttling")

        let options = SwitcherAction.allCases
        precondition(options.map(\.rawValue) == ["hud", "caret", "lock", "reset", "update"])
        precondition(options.map(\.title) == ["右上角浮窗", "文字游標提示", "鎖定浮窗位置", "移回右上角", "檢查更新…"])
        precondition(SwitcherAction.name.rawValue == "com.jerming.KanaBopoA.switcher.action")
        precondition(SwitcherAction.domain == "local.jerming.TypeSwitchMini")
        let stored = ["showHUD": false, "smartCaret": false, "locked": true]
        let fresh = options.map { $0.checked { _ in nil } }
        let changed = options.map { $0.checked { stored[$0] } }
        precondition(fresh == [true, true, false, nil, nil])
        precondition(changed == [false, false, true, nil, nil])
        precondition(SwitcherAction(rawValue: "preferences") == nil)
        print("PASS switcher menu titles, commands and checkmarks")
        func update(_ available: Any?, _ checked: Any? = nil, current: String? = "4.0.1") -> String {
            SwitcherAction.updateTitle(installed: current, available: available, checked: checked)
        }
        let manual = "檢查更新…"
        precondition(update(nil) == manual)
        precondition(update("4.0.2") == "⬇️ 更新至 4.0.2…")
        precondition(update("4.0.2", "4.0.1") == "⬇️ 更新至 4.0.2…")
        precondition(update("4.10", current: "4.9.99") == "⬇️ 更新至 4.10…")
        precondition(update("4.0.10", current: "4.0.9") == "⬇️ 更新至 4.0.10…")
        precondition(update(nil, "4.0.1") == "當下最新")
        precondition(update("4.0.1", "4.0.1") == "當下最新")
        precondition(update("3.9", "4.0.1") == "當下最新")
        precondition(update("4.0", "4.0", current: "4.0.0") == manual)
        precondition(update("4.0.0", "4.0.0", current: "4.0") == manual)
        precondition(update(nil, "4.0.0") == manual && update(nil, "4.0.2") == manual)
        precondition(update("4.1", current: nil) == manual && update("4.1", "", current: "") == manual)
        precondition(update(42, true) == manual && update(["9.2"], ["4.0.1"]) == manual)
        for bad in ["", ".", "9", "-9.3", "09.3", "9.+3", "9.3.", "9.3\n", "９.３", "9.3.0.0",
                    "9.3-beta", "v9.3", "https://example.org/9.3", "4.0.1", "4.0", "3.99.99",
                    "9223372036854775808.1", String(repeating: "9", count: 1000) + ".0"] {
            precondition(update(bad) == manual)
        }
        print("PASS IMK update indicator, exact current marker, invalid versions and numeric ordering")

        precondition(MenuAction.about.rawValue == "about")
        precondition(MenuAction.systemReport.rawValue == "systemReport")
        precondition(MenuAction.preferencesChanged.rawValue == "preferencesChanged")
        precondition(MenuAction.settingsDidSync != MenuAction.preferencesDidChange)
        for action in [MenuAction.userPhrases, .excludedPhrases, .reloadPhrases, .syncSettings, .about,
                       .systemReport, .preferencesChanged] {
            let notification = Notification(name: MenuAction.name, object: action.rawValue)
            precondition(MenuAction(notification: notification) == action)
            precondition(MenuAction(arguments: ["engine", "--action", action.rawValue]) == action)
            precondition(MenuAction(arguments: ["engine", "--action", action.rawValue, "/tmp/file"]) == nil)
            precondition(MenuAction(notification: .init(name: MenuAction.name, object: action.rawValue,
                                                       userInfo: ["path": "/tmp/file"])) == nil)
        }
        for invalid in ["", "preferences", "showAbout:", "about ", "userPhrases ", "/tmp/data.txt", "file:///tmp/a",
                        "https://example.com/", "syncSettings=true", "reloadPhrases\n", "runScript"] {
            precondition(MenuAction(arguments: ["engine", "--action", invalid]) == nil)
            precondition(MenuAction(notification: .init(name: MenuAction.name, object: invalid)) == nil)
        }
        precondition(MenuAction(arguments: ["engine", "--action"]) == nil)
        precondition(MenuAction(arguments: ["engine", "--action", "userPhrases", "extra"]) == nil)
        precondition(MenuAction(notification: .init(name: MenuAction.name, object: 1)) == nil)
        precondition(MenuAction(notification: .init(name: .init("other"), object: "syncSettings")) == nil)
        precondition(MenuAction(notification: .init(name: MenuAction.name, object: "userPhrases",
                                                   userInfo: ["path": "/tmp/a"])) == nil)

        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try checkPhraseHooks(in: root)
        let file = root.appendingPathComponent("data.txt")
        let link = root.appendingPathComponent("alias.txt")
        let hard = root.appendingPathComponent("hard.txt")
        let script = root.appendingPathComponent("script.sh")
        try Data("測試".utf8).write(to: file, options: .withoutOverwriting)
        try Data().write(to: script, options: .withoutOverwriting)
        precondition(MenuAction.isPhraseFile(file))
        precondition(!MenuAction.isPhraseFile(script))
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        precondition(!MenuAction.isPhraseFile(link))
        try fm.linkItem(at: file, to: hard)
        precondition(!MenuAction.isPhraseFile(hard))
        print("PASS menu actions, argument validation and phrase file checks")

        precondition(SettingsRoute.present.rawValue == "local.jerming.TypeSwitchMini.present")
        precondition(SettingsRoute.launchArguments == ["--settings"])
        precondition(!SettingsRoute.trusted(root))
        precondition(!SettingsRoute.trusted(link))
        precondition(!SettingsRoute.trusted(URL(string: "https://example.org")!))
        let running = await SettingsRoute.openHost(
            notify: { true }, locate: { fatalError() }, launch: { _ in fatalError() })
        precondition(running)
        var polls = 0
        let justStarted = await SettingsRoute.openHost(
            notify: { polls += 1; return polls == 2 }, locate: { nil }, launch: { _ in fatalError() })
        precondition(justStarted)
        let missing = await SettingsRoute.openHost(
            notify: { false }, locate: { nil }, launch: { _ in fatalError() })
        precondition(!missing)
        for canLaunch in [true, false] {
            var attempts = 0
            let result = await SettingsRoute.openHost(
                notify: { false }, locate: { root }, launch: { url in
                    precondition(url == root)
                    attempts += 1
                    return canLaunch
                })
            precondition(attempts == 1 && result == canLaunch)
        }
        print("PASS unified settings route, trust checks, startup race and local recovery")
    }

    private static func checkPhraseHooks(in root: URL) throws {
        let fm = FileManager.default
        let directory = root.appendingPathComponent("詞彙 測試", isDirectory: true)
        let old = directory.appendingPathComponent("KanaBopoAIME.app/Contents/Resources/add-phrase-hook.sh")
        let script = directory.appendingPathComponent("自訂 腳本.sh")
        let alias = directory.appendingPathComponent("alias.sh")
        let result = directory.appendingPathComponent("result.txt")
        try fm.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = Data(#"printf '%s' "$0|$1|$#" > result.txt"#.utf8)
        try source.write(to: old, options: .withoutOverwriting)
        try source.write(to: script, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: old.path)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: script.path)
        try fm.createSymbolicLink(at: alias, withDestinationURL: script)
        for invalid in ["", "-c", "self.sh", directory.path, alias.path, old.path,
                        script.path + "\0anything", script.path + ".missing"] {
            precondition(PhraseHook.openScript(invalid) == nil)
        }
        precondition(PhraseHook.isRetired(old.path.uppercased()))
        PhraseHook.run(script: old.path, directory: directory.path, text: "測試")
        precondition(!fm.fileExists(atPath: result.path))
        let phrase = "測試 $0 ; \"\n另起一行"
        PhraseHook.run(script: script.path, directory: directory.path, text: phrase)
        let output = try String(contentsOf: result, encoding: .utf8)
        precondition(output == "\(script.path)|\(phrase)|1")
        try fm.setAttributes([.posixPermissions: 0o620], ofItemAtPath: script.path)
        precondition(PhraseHook.openScript(script.path) == nil)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: script.path)
        try fm.linkItem(at: script, to: directory.appendingPathComponent("hard.sh"))
        precondition(PhraseHook.openScript(script.path) == nil)
        print("PASS explicit custom phrase script, argument boundaries and retired hook rejection")
    }
}
