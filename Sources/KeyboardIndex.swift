import Foundation
import Darwin

/// Keyboard Settings can retain a separate, older input-source index. A fresh
/// TIS lookup in the installer then succeeds but Settings rejects the request.
/// Restrict this compatibility fix to the observed macOS 27 format. Only
/// invalidate a disposable cache. macOS still owns registration and consent.
enum KeyboardIndex {
    enum Result { case unchanged, deferred, refreshed, unavailable }
    static let settingsID = "com.apple.Keyboard-Settings.extension"
    private static let filename = "com.apple.IntlDataCache.le.kbdx"

    static func check(settingsRunning: Bool) -> Result {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return .unchanged }
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_CACHE_DIR, &path, path.count)
        guard n > 1, n <= path.count else { return .unavailable }
        let root = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        return repair(root: root, inputURL: BundledInput.destination, settingsRunning: settingsRunning)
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

        func matches(_ dir: Int32, _ name: String) -> Bool {
            var s = stat()
            return fstatat(dir, name, &s, AT_SYMLINK_NOFOLLOW) == 0
                && s.st_dev == info.st_dev && s.st_ino == info.st_ino && s.st_nlink == 1
                && s.st_size == info.st_size && s.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec
                && s.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
        }
    }

    // Both descriptors stay pinned to the user's directories. A new file
    // arriving under the original name always wins, including during rollback.
    static func repair(root: URL, inputURL: URL, settingsRunning: Bool) -> Result {
        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW
        let base = open(root.path, flags)
        guard base >= 0 else { return .unavailable }
        defer { close(base) }
        let dir = openat(base, settingsID, flags)
        guard dir >= 0 else { return errno == ENOENT ? .unchanged : .unavailable }
        defer { close(dir) }
        for fd in [base, dir] {
            var s = stat()
            guard fstat(fd, &s) == 0, s.st_uid == geteuid(), (s.st_mode & 0o022) == 0 else { return .unavailable }
        }
        var existing = stat()
        if fstatat(dir, filename, &existing, AT_SYMLINK_NOFOLLOW) != 0 {
            return errno == ENOENT ? .unchanged : .unavailable
        }
        guard let current = Index(base), let stale = Index(dir) else { return .unavailable }
        let id = InputChoice.integratedDomain
        guard current.contains(inputURL.path), current.contains(id + "\0"),
              current.contains(id + ".Bopomofo\0"),
              !stale.contains(id), !stale.contains(inputURL.path),
              (stale.info.st_mtimespec.tv_sec, stale.info.st_mtimespec.tv_nsec)
                < (current.info.st_mtimespec.tv_sec, current.info.st_mtimespec.tv_nsec)
        else { return .unchanged }
        if settingsRunning { return .deferred }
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
