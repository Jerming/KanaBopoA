import Foundation

@main
enum MenuActionTest {
    static func main() throws {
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
