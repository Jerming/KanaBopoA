import AppKit
import Darwin
import Security

/// One request per authenticated, local connection. Never log an input fragment.
/// A lost acknowledgement does not imply non-delivery. Do not repeat a write.
nonisolated enum NativeTransport {
    struct Request: Codable, Sendable {
        let editor: Int32
        let stamp: Double
        let text: String
        let start: Int
        let length: Int

        var valid: Bool {
            let age = ProcessInfo.processInfo.systemUptime - stamp
            guard (0...0.25).contains(age), editor > 1, editor != getpid() else { return false }
            if text.isEmpty {
                return (1...36).contains(length) && start >= 0 && start <= Int(Int32.max) - length
            }
            return start == -1 && length == 0 && (1...36).contains(text.utf16.count)
                && text.unicodeScalars.allSatisfy {
                    (32...126).contains($0.value) || (0x3000...0x30ff).contains($0.value)
                    || (0x3400...0x9fff).contains($0.value) || [0xff01, 0xff1f].contains($0.value)
                }
        }
    }

    private static let host = "local.jerming.TypeSwitchMini"
    private static let ime = "local.jerming.inputmethod.KanaBopoA"
    private static let io = DispatchQueue(label: "guBopomofo.local.delivery", qos: .userInitiated)
    // Both properties belong exclusively to the serial listener queue.
    private nonisolated(unsafe) static var listener: DispatchSourceRead?
    private nonisolated(unsafe) static var latest: Double = 0

    private static func trusted(_ fd: Int32, id: String, pid: pid_t? = nil) -> Bool {
        var uid: uid_t = 0, gid: gid_t = 0, peer: pid_t = 0
        var size = socklen_t(MemoryLayout.size(ofValue: peer))
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &peer, &size) == 0,
              size == MemoryLayout<pid_t>.size, peer > 1, peer != getpid(),
              pid == nil || pid == peer else { return false }
        var token = audit_token_t()
        size = socklen_t(MemoryLayout.size(ofValue: token))
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == MemoryLayout<audit_token_t>.size else { return false }
        let attrs = [kSecGuestAttributeAudit as String: Data(bytes: &token, count: Int(size))]
        let rule = "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"ATWQ6C83AD\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var code: SecCode?, signed: SecStaticCode?, requirement: SecRequirement?, info: CFDictionary?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecCodeCopyGuestWithAttributes(nil, attrs as CFDictionary, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &signed) == errSecSuccess, let signed,
              SecCodeCopySigningInformation(signed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let flags = (info as? [String: Any])?[kSecCodeInfoFlags as String] as? NSNumber else { return false }
        return flags.uint32Value & SecCodeSignatureFlags.runtime.rawValue != 0
    }

    private static func address(_ pid: pid_t, use: (UnsafePointer<sockaddr>, socklen_t) -> Bool) -> Bool {
        let root = FileManager.default.temporaryDirectory.path
        var st = stat()
        guard lstat(root, &st) == 0, st.st_uid == geteuid(), st.st_mode & S_IFMT == S_IFDIR,
              st.st_mode & 0o077 == 0 else { return false }
        let path = (root + "/guBopomofo.\(pid).sock").utf8CString.map { UInt8(bitPattern: $0) }
        var addr = sockaddr_un()
        guard path.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return false }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path) }
        return withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                use($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    private static func configure(_ fd: Int32) -> Bool {
        var yes: Int32 = 1
        return fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 && fcntl(fd, F_SETFL, O_NONBLOCK) == 0
            && setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    private static func readable(_ fd: Int32, until end: Double) -> Bool {
        let ms = Int32(max(0, min(350, (end - ProcessInfo.processInfo.systemUptime) * 1000)))
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return ms > 0 && poll(&p, 1, ms) == 1 && p.revents & Int16(POLLIN | POLLHUP) != 0
    }

    static func send(_ req: Request) -> Bool {
        guard Bundle.main.bundleIdentifier == host, req.valid,
              let data = try? JSONEncoder().encode(req), data.count <= 512 else { return false }
        let engines = NSRunningApplication.runningApplications(withBundleIdentifier: ime)
        guard engines.count == 1, let pid = engines.first?.processIdentifier, pid > 1 else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard configure(fd), address(pid, use: { connect(fd, $0, $1) == 0 }),
              trusted(fd, id: ime, pid: pid), req.valid,
              data.withUnsafeBytes({ Darwin.send(fd, $0.baseAddress!, $0.count, 0) }) == data.count,
              shutdown(fd, SHUT_WR) == 0, readable(fd, until: req.stamp + 0.35) else { return false }
        var result: UInt8 = 0
        return recv(fd, &result, 1, 0) == 1 && result == 1
    }

    private static func receive(_ fd: Int32) -> Request? {
        let end = ProcessInfo.processInfo.systemUptime + 0.25
        guard configure(fd), trusted(fd, id: host) else { return nil }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 513)
        while readable(fd, until: end) {
            let n = recv(fd, &buffer, 513, 0)
            guard n >= 0, data.count + n <= 512 else { return nil }
            if n == 0 { return try? JSONDecoder().decode(Request.self, from: data) }
            data.append(contentsOf: buffer.prefix(n))
        }
        return nil
    }

    static func listen(_ handler: @escaping @MainActor @Sendable (Request) -> Bool) {
        guard Bundle.main.bundleIdentifier == ime else { return }
        io.async {
            guard listener == nil else { return }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { return }
            // Never unlink or overwrite a pre-existing path. Each process has its own address.
            guard configure(fd), address(getpid(), use: { Darwin.bind(fd, $0, $1) == 0 }),
                  Darwin.listen(fd, 2) == 0 else { close(fd); return }
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: io)
            source.setEventHandler {
                let connection = accept(fd, nil, nil)
                guard connection >= 0 else { return }
                guard let req = receive(connection), req.valid, req.stamp > latest else {
                    close(connection)
                    return
                }
                latest = req.stamp
                DispatchQueue.main.async {
                    defer { close(connection) }
                    var reply: UInt8 = req.valid && handler(req) ? 1 : 0
                    _ = Darwin.send(connection, &reply, 1, 0)
                }
            }
            source.setCancelHandler { close(fd) }
            listener = source
            source.resume()
        }
    }
}
