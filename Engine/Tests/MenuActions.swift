import Foundation

@main
enum MenuActionTest {
    static func main() throws {
        var status = InputCaretStatus()
        let now = ContinuousClock.now
        precondition(InputCaretStatus.channel.rawValue == "com.jerming.KanaBopoA.engine.caret")
        precondition(status.message(visible: false, now: now) == "unavailable")
        precondition(status.message(visible: false, now: now) == nil)
        precondition(status.retryDelay() == 0.20)
        precondition(status.retryDelay() == 0.35)
        precondition(status.retryDelay() == nil)
        precondition(status.message(visible: true, now: now) == "visible")
        for ms in 1..<900 {
            precondition(status.message(visible: true, now: now + .milliseconds(ms)) == nil)
        }
        precondition(status.message(visible: true, now: now + .milliseconds(900)) == "visible")
        precondition(status.message(visible: false, now: now + .milliseconds(901)) == "unavailable")
        precondition(status.message(visible: false, now: now + .seconds(3)) == nil)
        precondition(status.retryDelay() == 0.20)
        let cursor = NSRange(location: 12, length: 0)
        precondition(InputCaretGeometry.index(selected: cursor, marked: .init(location: NSNotFound, length: 0)) == 0)
        precondition(InputCaretGeometry.index(selected: cursor, marked: .init(location: 10, length: 3)) == 2)
        precondition(InputCaretGeometry.index(selected: cursor, marked: .init(location: 10, length: 1)) == nil)
        let monitor = CGRect(x: -1280, y: 0, width: 1280, height: 800)
        let screens = [(frame: monitor, visible: monitor)]
        precondition(InputCaretGeometry.origin(.zero, screens: screens) == nil)
        let rect = CGRect(x: -8, y: 775, width: 1, height: 18)
        let origin = InputCaretGeometry.origin(rect, screens: screens)!
        precondition(monitor.contains(CGRect(origin: origin, size: InputCaretGeometry.size)))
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

        for action in [MenuAction.userPhrases, .excludedPhrases, .reloadPhrases, .syncSettings] {
            let notification = Notification(name: MenuAction.name, object: action.rawValue)
            precondition(MenuAction(notification: notification) == action)
            precondition(MenuAction(arguments: ["engine", "--action", action.rawValue]) == action)
        }
        for invalid in ["", "preferences", "userPhrases ", "/tmp/data.txt", "file:///tmp/a",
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
    }
}
