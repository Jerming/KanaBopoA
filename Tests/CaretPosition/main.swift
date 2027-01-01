import Foundation

let origin = CGPoint(x: -312.5, y: 607.25)
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--sender" {
    let host = getppid()
    precondition(host > 1 && CommandLine.arguments[2] == String(host))
    // Address only the parent test process. Never discover an installed host.
    alarm(5)
    CaretPositionChannel.send(origin, owner: getpid(), to: host)
    CaretPositionChannel.send(nil, owner: getpid(), to: host)
    // The sender queues asynchronously. Stay alive until the parent closes the pipe.
    _ = FileHandle.standardInput.readData(ofLength: 1)
    exit(0)
}

func roundTrip() throws {
    var points: [CGPoint?] = []
    let sender = Process()
    sender.executableURL = Bundle.main.executableURL!
    sender.arguments = ["--sender", String(getpid())]
    let pipe = Pipe()
    sender.standardInput = pipe
    guard let channel = CaretPositionChannel(receive: { point, owner in
        precondition(Thread.isMainThread && owner == sender.processIdentifier)
        points.append(point)
    }) else {
        fputs("Cannot register caret position test port\n", stderr)
        exit(1)
    }
    try sender.run()
    withExtendedLifetime(channel) {
        let deadline = ContinuousClock.now + .seconds(3)
        while points.count < 2 && sender.isRunning && ContinuousClock.now < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.02, true)
        }
        pipe.fileHandleForWriting.closeFile()
        sender.waitUntilExit()
        precondition(sender.terminationStatus == 0 && points == [origin, nil], "Expected ordered point and nil")
    }
}

alarm(12)
try roundTrip()
try roundTrip() // Deinit must free the same PID-specific port for another listener.
print("PASS • cross-process caret position, owner, ordered nil and port re-registration")
