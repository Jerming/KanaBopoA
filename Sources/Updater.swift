import AppKit
import Darwin

/// Keep a copy of the currently installed program on the same volume until
/// Launch Services confirms the replacement has launched.
struct UpdateTransaction {
    enum Failure: LocalizedError {
        case location, changed, exchange, launch, rollback(URL)
        var errorDescription: String? {
            switch self {
            case .location:
                return "請將 App 移到可寫入的「應用程式」資料夾，從那裡開啟後再試。"
            case .changed: return "安裝位置已變更，請重新開啟 App 再試。"
            case .exchange: return "無法替換 App，請檢查資料夾權限和可用空間。"
            case .launch: return "新版未能啟動，已還原原本的 App。"
            case let .rollback(url): return "未能自動還原，原本的 App 保存在\n" + url.path
            }
        }
    }
    private let folder: URL
    private let original: Data
    private let manager = FileManager.default
    let destination: URL
    let staged: URL
    let image: URL

    private static func identity(_ app: URL) throws -> Data {
        let info = try FileManager.default.attributesOfItem(atPath: app.path)
        guard info[.type] as? FileAttributeType == .typeDirectory,
              let inode = info[.systemFileNumber] as? NSNumber,
              let device = info[.systemNumber] as? NSNumber else { throw Failure.changed }
        return Data("\(device):\(inode)".utf8)
    }

    init(at url: URL) throws {
        let parent = url.deletingLastPathComponent()
        let folder = parent.appendingPathComponent(".KanaBopoA-" + UUID().uuidString, isDirectory: true)
        guard url.isFileURL, url.pathExtension == "app", !url.pathComponents.contains("AppTranslocation"),
              manager.isWritableFile(atPath: parent.path), manager.isWritableFile(atPath: url.path)
        else { throw Failure.location }
        original = try Self.identity(url)
        guard mkdir(folder.path, 0o700) == 0 else { throw Failure.location }
        self.folder = folder
        destination = url
        staged = folder.appendingPathComponent("あㄅA 輸入切換.app", isDirectory: true)
        image = folder.appendingPathComponent("update.dmg")
    }

    private func exchange() -> Bool {
        renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0
    }

    @MainActor
    func install(launch: (URL) async throws -> Void) async throws {
        let replacement = try Self.identity(staged)
        guard try Self.identity(destination) == original else { throw Failure.changed }
        guard exchange() else { throw Failure.exchange }
        do {
            try await launch(destination)
        } catch {
            guard (try? Self.identity(staged)) == original, (try? Self.identity(destination)) == replacement,
                  exchange() else { throw Failure.rollback(staged) }
            throw Failure.launch
        }
    }

    func cleanUp() {
        // Never remove a backup if rolling back has failed.
        guard (try? Self.identity(staged)) != original else { return }
        try? manager.removeItem(at: folder)
    }

    func finish() {
        if (try? Self.identity(staged)) == original { try? manager.removeItem(at: folder) }
    }
}

final class AppUpdater {
    private let model: AppModel
    private(set) var installing = false
    private let monitor: UpdateMonitor
    init(model: AppModel, monitor: UpdateMonitor) {
        self.model = model
        self.monitor = monitor
    }

    @MainActor
    func check() async {
        guard model.updateStatus == nil else { return }
        model.updateStatus = "檢查中…"
        defer { model.updateStatus = nil }
        guard let label = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let current = MiniVersion(label) else {
            alert("無法檢查更新", "無法辨識目前版本。")
            return
        }
        do {
            guard let release = try await monitor.checkNow(), release.version > current else {
                alert(model.isUpToDate ? "當下最新" : "目前沒有可用的更新", "你正在使用「小古注音」\(current)。")
                return
            }
            guard alert("更新到 \(release.version)？", "目前版本是 \(current)。更新會從 GitHub 下載新版，安裝後自動重新開啟。",
                        confirm: "更新") else { return }
            let change = try UpdateTransaction(at: Bundle.main.bundleURL)
            defer { change.cleanUp() }
            installing = true
            defer { installing = false }
            model.updateStatus = "下載中…"
            try await MiniFeed.download(release, to: change.image)
            model.updateStatus = "驗證中…"
            try await Task.detached(priority: .userInitiated) {
                try UpdatePackage.stage(image: change.image, to: change.staged, version: release.version.description)
            }.value
            model.updateStatus = "重新開啟中…"
            try await change.install(launch: Self.launchReplacement)
            change.finish()
            installing = false
            NSApp.terminate(nil)
        } catch {
            alert("更新未完成", error.localizedDescription)
        }
    }

    @MainActor @discardableResult
    private func alert(_ title: String, _ message: String, confirm: String? = nil) -> Bool {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = message
        dialog.addButton(withTitle: confirm ?? "好")
        if confirm != nil { dialog.addButton(withTitle: "稍後").keyEquivalent = "\u{1b}" }
        NSApp.activate(ignoringOtherApps: true)
        return dialog.runModal() == .alertFirstButtonReturn
    }

    static let previousPID = "--updated-from"

    @MainActor
    static func launchReplacement(at url: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        config.arguments = [previousPID, String(getpid())]
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        guard app.processIdentifier != getpid(), app.bundleIdentifier == Bundle.main.bundleIdentifier,
              app.bundleURL?.standardizedFileURL == url.standardizedFileURL else {
            throw UpdateTransaction.Failure.launch
        }
        for _ in 0..<100 {
            if app.isTerminated { break }
            if app.isFinishedLaunching { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw UpdateTransaction.Failure.launch
    }
}
