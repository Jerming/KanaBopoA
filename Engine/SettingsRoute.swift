import AppKit
import Security

/// Only the switcher owns the unified settings window. No path, selector or
/// arguments are ever taken from another process.
@MainActor
final class SettingsRoute {
    static let present = Notification.Name("local.jerming.TypeSwitchMini.present")
    static let launchArguments = ["--settings"]
    private var opening = false

    func show(fallback: @escaping @MainActor () -> Void) {
        guard !opening else { return }
        opening = true
        Task { @MainActor in
            defer { opening = false }
            if !(await Self.openHost()) { fallback() }
        }
    }

    static func openHost(
        notify: @MainActor () -> Bool = notifyRunningHost,
        locate: @MainActor () async -> URL? = installedHost,
        launch: @MainActor (URL) async -> Bool = launchHost
    ) async -> Bool {
        if notify() { return true }
        let url = await locate()
        // The switcher might have finished launching while its signature was checked.
        if notify() { return true }
        guard let url else { return false }
        if await launch(url) { return true }
        return notify()
    }

    private static func notifyRunningHost() -> Bool {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: SwitcherAction.domain)
            .contains(where: { !$0.isTerminated && $0.isFinishedLaunching }) else { return false }
        DistributedNotificationCenter.default().postNotificationName(
            present, object: nil, userInfo: nil, deliverImmediately: true)
        return true
    }

    private static func launchHost(_ url: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = launchArguments
        configuration.promptsUserIfNeeded = false
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        else { return false }
        return app.bundleIdentifier == SwitcherAction.domain && !app.isTerminated
    }

    // Keep Security.framework and file access off the IMK event path.
    private static func installedHost() async -> URL? {
        await Task.detached(priority: .userInitiated) {
            let folders = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
            for folder in folders {
                for name in ["あㄅA 輸入切換.app", "小古注音.app"] {
                    let url = folder.appendingPathComponent(name, isDirectory: true)
                    if trusted(url) { return url }
                }
            }
            return nil
        }.value
    }

    nonisolated static func trusted(_ url: URL) -> Bool {
        let identity = """
        anchor apple generic and identifier "\(SwitcherAction.domain)" and
        certificate 1[field.1.2.840.113635.100.6.2.6] exists and
        certificate leaf[field.1.2.840.113635.100.6.1.13] exists and
        certificate leaf[subject.OU] = "ATWQ6C83AD"
        """
        var requirement: SecRequirement?
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard url.isFileURL, url.resolvingSymlinksInPath().path == url.path,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              SecRequirementCreateWithString(identity as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        else { return false }
        return true
    }
}
