import Darwin
import Foundation

/// Synchronous checks for the background updater. Never launches or replaces an installed app.
enum UpdatePackage {
    private static let name = "あㄅA 輸入切換"
    private static let bundleID = "local.jerming.TypeSwitchMini"
    private static func requirement(_ bundleID: String) -> String {
        """
        anchor apple generic and identifier "\(bundleID)" and
        certificate 1[field.1.2.840.113635.100.6.2.6] exists and
        certificate leaf[field.1.2.840.113635.100.6.1.13] exists and
        certificate leaf[subject.OU] = "ATWQ6C83AD"
        """
    }
    private static let fm = FileManager.default
    private static let diskTool = "/usr/bin/hdiutil"

    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func stage(image: URL, to stagedApp: URL, version: String) throws {
        let parent = stagedApp.deletingLastPathComponent()
        guard image.isFileURL, kind(image) == .typeRegular,
              stagedApp.isFileURL, stagedApp.lastPathComponent == name + ".app",
              kind(parent) == .typeDirectory else {
            throw Failure("找不到更新映像檔，或暫存位置不正確。")
        }
        guard kind(stagedApp) == nil else {
            throw Failure("暫存位置已有同名檔案，已保留原檔。")
        }

        let scratch = try privateDirectory(in: parent)
        defer { try? fm.removeItem(at: scratch) }
        let copy = scratch.appendingPathComponent(name + ".app", isDirectory: true)
        try withMountedImage(image) { disk in
            let source = disk.appendingPathComponent(name + ".app", isDirectory: true)
            try verify(source, version: version)
            do { try fm.copyItem(at: source, to: copy) }
            catch { throw Failure("無法複製更新程式到暫存資料夾，請檢查磁碟空間與寫入權限。") }
        }

        try verify(copy, version: version)
        // Keep both paths on one volume. A concurrent updater must never be overwritten.
        guard renamex_np(copy.path, stagedApp.path, UInt32(RENAME_EXCL)) == 0 else {
            throw Failure("無法儲存已驗證的更新程式，請確認暫存位置可用。")
        }
    }

    static func verify(_ app: URL, version: String) throws {
        // Swift String equality accepts canonical Unicode equivalents on HFS+ and APFS.
        guard app.isFileURL, app.lastPathComponent == name + ".app", kind(app) == .typeDirectory else {
            throw Failure("找不到「\(name)」或 App 名稱不符。")
        }
        try checkContents(app)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let plist = contents.appendingPathComponent("Info.plist")
        let executable = contents.appendingPathComponent("MacOS").appendingPathComponent(name)
        guard let size = try? plist.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 1_048_576, let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleName"] as? String == name,
              info["CFBundleExecutable"] as? String == name,
              info["CFBundlePackageType"] as? String == "APPL",
              kind(executable) == .typeRegular, fm.isExecutableFile(atPath: executable.path) else {
            throw Failure("更新程式的識別碼、名稱或執行檔不正確。")
        }
        guard !version.isEmpty, info["CFBundleShortVersionString"] as? String == version else {
            throw Failure("更新程式的版本和預期版本 \(version) 不符。")
        }
        if let release = MiniVersion(version), release >= MiniVersion("1.4")! {
            let resource = contents.appendingPathComponent("Resources/KanaBopoA-IME.zip")
            guard kind(resource) == .typeRegular,
                  let size = try? resource.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0 else { throw Failure("更新檔缺少內建注音元件，已保留原版。") }
        }
        try verifyCode(app, identifier: bundleID, executable: executable, info: info)
    }

    static func verifyCode(_ app: URL, identifier: String, executable: URL, info: [String: Any]) throws {
        #if LOCAL_ENGINE_BUILD
        if identifier == InputChoice.integratedDomain {
            try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", app.path], failure: "本機開發引擎簽章無效。")
            return
        }
        #endif
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures",
                                      "-R=" + requirement(identifier), app.path],
                failure: "更新程式的簽章無效，或簽署者不符。")
        let system = ProcessInfo.processInfo.operatingSystemVersion
        guard let minimum = info["LSMinimumSystemVersion"] as? String,
              let required = MiniVersion(minimum),
              let current = MiniVersion("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"),
              current >= required,
              let architectures = CFBundleCopyExecutableArchitecturesForURL(executable as CFURL) as? [Int],
              architectures == [Int(CPU_TYPE_ARM64)] else {
            throw Failure("這份更新不適用於本機的處理器或 macOS 版本，已保留原版。")
        }
        let message = "macOS 無法確認這份更新已通過 Apple 公證。"
        let report = try run("/usr/sbin/spctl", ["--assess", "--type", "execute", "-vv", app.path],
                             failure: message, report: true)
        guard report.split(whereSeparator: \.isNewline).contains("source=Notarized Developer ID") else {
            throw Failure(message)
        }
    }

    static func kind(_ url: URL) -> FileAttributeType? {
        try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
    }

    static func checkContents(_ app: URL) throws {
        let invalid = Failure("更新程式含有連結、無法讀取或超出 App 範圍的檔案。")
        let prefix = app.standardizedFileURL.path + "/"
        var failed = false
        guard let entries = fm.enumerator(at: app, includingPropertiesForKeys: [],
                                          errorHandler: { _, _ in failed = true; return false }) else {
            throw invalid
        }
        for case let url as URL in entries {
            guard url.standardizedFileURL.path.hasPrefix(prefix),
                  let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let type = attrs[.type] as? FileAttributeType,
                  type == .typeDirectory || (type == .typeRegular && attrs[.referenceCount] as? Int == 1)
            else { throw invalid }
        }
        if failed { throw invalid }
    }

    static func privateDirectory(in parent: URL) throws -> URL {
        let path = parent.appendingPathComponent(".update-" + UUID().uuidString, isDirectory: true)
        guard mkdir(path.path, 0o700) == 0 else { throw Failure("無法建立更新所需的暫存資料夾。") }
        return path
    }

    private static func withMountedImage(_ image: URL, read: (URL) throws -> Void) throws {
        let root = try privateDirectory(in: fm.temporaryDirectory)
        defer { _ = rmdir(root.path) }
        let mount = try privateDirectory(in: root)
        // Never recursively remove a mount point, even when detaching fails.
        defer { _ = rmdir(mount.path) }
        try run(diskTool, ["attach", "-readonly", "-verify", "-nobrowse", "-noautoopen",
                           "-mountpoint", mount.path, image.path], failure: "無法唯讀掛載更新映像檔。")
        defer {
            _ = try? run(diskTool, ["detach", mount.path], failure: "無法退出更新映像檔。")
        }
        guard (try? mount.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true else {
            throw Failure("更新映像檔未以唯讀模式掛載。")
        }
        try read(mount)
    }

    @discardableResult
    static func run(_ executable: String, _ arguments: [String],
                            failure: String, report: Bool = false) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        // hdiutil emits deprecation notices on macOS 27 even for successful commands.
        let output = Pipe()
        if report { process.standardError = output }
        else { process.standardError = FileHandle.nullDevice }
        do { try process.run() }
        catch { throw Failure(failure) }
        let data = report ? output.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw Failure(failure) }
        return String(decoding: data, as: UTF8.self)
    }
}
