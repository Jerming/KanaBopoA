import Foundation
import Darwin

/// On macOS 27 a sandboxed client can still be using an earlier keyboard
/// catalog even when TIS and an editor in the installer both see the new IME.
/// Invalidate only verified, obsolete copies. macOS recreates the catalog.
enum KeyboardIndex {
    enum Result { case unchanged, deferred, refreshed, unavailable }
    static let settingsID = "com.apple.Keyboard-Settings.extension"
    private static let filename = "com.apple.IntlDataCache.le.kbdx"

    private static var cacheRoot: URL? {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return nil }
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_CACHE_DIR, &path, path.count)
        guard n > 1, n <= path.count else { return nil }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    static func check(settingsRunning: Bool) -> Result {
        guard let root = cacheRoot else { return .unchanged }
        return repair(root: root, inputURL: BundledInput.destination, settingsRunning: settingsRunning)
    }

    static func repairClients() -> Int {
        guard let root = cacheRoot else { return 0 }
        return repairClients(root: root, inputURL: BundledInput.destination)
    }

    private struct Index {
        let info: stat
        let bytes: Data

        init?(_ dir: Int32) {
            let fd = openat(dir, filename, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var s = stat()
            guard fstat(fd, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG,
                  s.st_uid == geteuid(), s.st_nlink == 1, (s.st_mode & 0o022) == 0,
                  (4096...4 * 1024 * 1024).contains(s.st_size) else { return nil }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            guard let data = try? handle.read(upToCount: Int(s.st_size)), data.count == s.st_size,
                  data.starts(with: [0x64,0x63,0x61,0x63,0x78,0x64,0x62,0x6b,0x25,0,0,0,0x58,0x44,0x42,0x4b]),
                  data.range(of: Data("com.apple.inputmethod.TCIM\0".utf8)) != nil,
                  data.range(of: Data("/System/Library/Input Methods/TCIM.app".utf8)) != nil
            else { return nil }
            info = s
            bytes = data
        }

        func contains(_ value: String) -> Bool { bytes.range(of: Data(value.utf8)) != nil }

        func includesInput(at url: URL) -> Bool {
            let id = InputChoice.integratedDomain
            return (contains(url.path + "\0") || contains(url.path + "/\0"))
                && contains(id + "\0") && contains(id + ".Bopomofo\0")
        }

        func matches(_ dir: Int32, _ name: String) -> Bool {
            var s = stat()
            return fstatat(dir, name, &s, AT_SYMLINK_NOFOLLOW) == 0
                && s.st_dev == info.st_dev && s.st_ino == info.st_ino && s.st_nlink == 1
                && s.st_mode == info.st_mode && s.st_uid == info.st_uid
                && s.st_size == info.st_size && s.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec
                && s.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
        }
    }

    private static let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW

    private static func owned(_ dir: Int32) -> Bool {
        var s = stat()
        return fstat(dir, &s) == 0 && s.st_uid == geteuid() && (s.st_mode & 0o022) == 0
    }

    // Scan only immediate children of the current user's cache directory, once
    // per setup. Settings is separate because it may be presenting consent.
    static func repairClients(root: URL, inputURL: URL) -> Int {
        let base = open(root.path, flags)
        guard base >= 0 else { return 0 }
        defer { close(base) }
        guard owned(base), let current = Index(base), current.includesInput(at: inputURL),
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path)
        else { return 0 }
        var count = 0
        for name in names where !name.hasPrefix(".") && name.caseInsensitiveCompare(settingsID) != .orderedSame {
            if invalidate(base: base, current: current, inputURL: inputURL,
                          client: name, inUseBySettings: false) == .refreshed { count += 1 }
        }
        return count
    }

    static func repair(root: URL, inputURL: URL, settingsRunning: Bool) -> Result {
        let base = open(root.path, flags)
        guard base >= 0 else { return .unavailable }
        defer { close(base) }
        guard owned(base), let current = Index(base) else { return .unavailable }
        guard current.includesInput(at: inputURL) else { return .unchanged }
        return invalidate(base: base, current: current, inputURL: inputURL,
                          client: settingsID, inUseBySettings: settingsRunning)
    }

    // Both descriptors stay pinned to the user's directories. A new file
    // arriving under the original name always wins, including during rollback.
    private static func invalidate(base: Int32, current: Index, inputURL: URL,
                                   client: String, inUseBySettings: Bool) -> Result {
        let dir = openat(base, client, flags)
        guard dir >= 0 else { return errno == ENOENT ? .unchanged : .unavailable }
        defer { close(dir) }
        guard owned(dir) else { return .unavailable }
        var existing = stat()
        if fstatat(dir, filename, &existing, AT_SYMLINK_NOFOLLOW) != 0 {
            return errno == ENOENT ? .unchanged : .unavailable
        }
        guard let stale = Index(dir) else { return .unavailable }
        guard !stale.contains(InputChoice.integratedDomain), !stale.contains(inputURL.path),
              (stale.info.st_mtimespec.tv_sec, stale.info.st_mtimespec.tv_nsec)
                < (current.info.st_mtimespec.tv_sec, current.info.st_mtimespec.tv_nsec)
        else { return .unchanged }
        if inUseBySettings { return .deferred }
        guard current.matches(base, filename), stale.matches(dir, filename) else { return .unavailable }
        let staging = ".KanaBopoA-" + UUID().uuidString
        guard renameatx_np(dir, filename, dir, staging, UInt32(RENAME_EXCL)) == 0 else { return .unavailable }
        guard stale.matches(dir, staging), current.matches(base, filename), unlinkat(dir, staging, 0) == 0 else {
            _ = renameatx_np(dir, staging, dir, filename, UInt32(RENAME_EXCL))
            return .unavailable
        }
        return .refreshed
    }
}
