import Darwin
import Foundation

/// A hook is an explicit user choice. Neither the app bundle nor the phrase
/// directory supplies a default, including when an older installation set one.
enum PhraseHook {
    static func isRetired(_ path: String) -> Bool {
        (path as NSString).standardizingPath.lowercased()
            .hasSuffix(".app/contents/resources/add-phrase-hook.sh")
    }

    static func openScript(_ path: String) -> FileHandle? {
        guard path.hasPrefix("/"), !path.utf8.contains(0), !isRetired(path) else { return nil }
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1,
              info.st_mode & (S_IWGRP | S_IWOTH) == 0 else {
            close(fd)
            return nil
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    static func run(script: String, directory: String, text: String) {
        guard directory.hasPrefix("/"), !directory.utf8.contains(0),
              !text.utf8.contains(0), let handle = openScript(script) else { return }
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        process.environment = ["PATH": "/opt/homebrew/bin:/usr/bin:/usr/local/bin:/bin"]
        // Read the checked file descriptor instead of reopening a mutable path.
        // Shell source is constant. The script sees its own path in $0 and
        // the original phrase as a single argument in $1.
        process.standardInput = handle
        process.arguments = ["-c", ". /dev/fd/0", script, text]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            NSLog("Could not start the custom phrase script")
        }
    }
}
