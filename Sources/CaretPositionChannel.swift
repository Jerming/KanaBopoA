import AppKit

/// One-way, process-local addressing. No keystrokes, text or action requests.
final class CaretPositionChannel {
    private struct Position: Codable {
        let origin: CGPoint?
        let owner: pid_t
        let sent: TimeInterval
    }

    private static func name(_ pid: pid_t) -> CFString {
        "local.jerming.TypeSwitchMini.caret.\(pid)" as CFString
    }

    private static let delivery = DispatchQueue(label: "local.jerming.inputmethod.caret")

    static func send(_ point: CGPoint?, owner: pid_t) {
        guard let host = NSRunningApplication.runningApplications(
            withBundleIdentifier: "local.jerming.TypeSwitchMini"
        ).first(where: { !$0.isTerminated }) else { return }
        send(point, owner: owner, to: host.processIdentifier)
    }

    static func send(_ point: CGPoint?, owner: pid_t, to host: pid_t) {
        let message = Position(origin: point, owner: owner, sent: ProcessInfo.processInfo.systemUptime)
        // Discovery and delivery must never block an input method callback.
        delivery.async {
            guard let data = try? JSONEncoder().encode(message),
                  let port = CFMessagePortCreateRemote(nil, name(host)) else { return }
            CFMessagePortSendRequest(port, 1, data as CFData, 0, 0, nil, nil)
        }
    }

    private let receive: (CGPoint?, pid_t) -> Void
    private var port: CFMessagePort?

    // The run loop owns delivery on the main thread. Invalidate before releasing
    // the callback context, including when the host stops listening.
    init?(receive: @escaping (CGPoint?, pid_t) -> Void) {
        self.receive = receive
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        var unused = DarwinBoolean(false)
        let callback: CFMessagePortCallBack = { _, kind, bytes, info in
            guard kind == 1, let info, let bytes, CFDataGetLength(bytes) <= 256,
                  let report = try? JSONDecoder().decode(Position.self, from: bytes as Data),
                  report.owner > 0, (0...1).contains(ProcessInfo.processInfo.systemUptime - report.sent)
            else { return nil }
            let channel = Unmanaged<CaretPositionChannel>.fromOpaque(info).takeUnretainedValue()
            channel.receive(report.origin, report.owner)
            return nil
        }
        guard let port = CFMessagePortCreateLocal(nil, Self.name(getpid()), callback, &context, &unused),
              !unused.boolValue else { return nil }
        self.port = port
        guard let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    deinit {
        if let port { CFMessagePortInvalidate(port) }
    }
}
