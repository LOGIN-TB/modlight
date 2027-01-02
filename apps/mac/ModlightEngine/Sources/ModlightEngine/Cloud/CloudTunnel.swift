import Darwin
import Foundation

// The tunnel to modlight.cloud: wireproxy, WireGuard in user space, the same program as in the
// server. No network extension, no administrator password, nothing routed into the local network:
// the only thing it does is accept TCP on port 8080 of the tunnel address and hand it to ModLight's
// own listener on 127.0.0.1.

enum Wireproxy {
    /// The port the hub connects to inside the tunnel.
    static let tunnelPort = 8080

    /// wireproxy's configuration. Every value was checked against a strict pattern before.
    static func config(privateKey: String, _ c: CloudConfig, targetPort: Int) -> String {
        """
        [Interface]
        PrivateKey = \(privateKey)
        Address = \(c.address)

        [Peer]
        PublicKey = \(c.hub.publicKey)
        Endpoint = \(c.hub.endpoint)
        PersistentKeepalive = \(c.keepalive)

        [TCPServerTunnel]
        ListenPort = \(tunnelPort)
        Target = 127.0.0.1:\(targetPort)

        """
    }

    /// The newest handshake in wireproxy's /metrics (the `wg show` dump), or nil before the first.
    static func lastHandshake(_ metrics: String) -> Date? {
        let prefix = "last_handshake_time_sec="
        let newest = metrics.split(whereSeparator: \.isNewline).filter { $0.hasPrefix(prefix) }
            .compactMap { Double($0.dropFirst(prefix.count)) }.max() ?? 0
        return newest > 0 ? Date(timeIntervalSince1970: newest) : nil
    }

    /// Runs the program given as arguments and ends it when this shell's input closes. ModLight
    /// holds the other end of that pipe, so the tunnel cannot outlive it, not even after a crash:
    /// it would go on forwarding to a port that another program may get next.
    static let guardScript = """
    exec 3<&0
    "$@" </dev/null 3<&- & p=$!
    ( cat <&3 >/dev/null 2>&1; kill $p 2>/dev/null ) >/dev/null 2>&1 & w=$!
    trap 'kill $p 2>/dev/null' TERM INT HUP
    exec 3<&-
    wait $p; s=$?
    kill $w 2>/dev/null
    exit $s
    """

    /// A port nobody uses right now, for wireproxy's status page.
    static func freePort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0 }
        }
        return bound ? Int(UInt16(bigEndian: address.sin_port)) : nil
    }
}

/// Keeps wireproxy running with one configuration, restarts it when it stops, and reads its
/// handshakes.
public actor CloudTunnel {
    /// WireGuard drops a session without a handshake for 180 s; a little slack on top.
    static let handshakeFresh: TimeInterval = 200
    /// Without a handshake for this long the program starts anew, e.g. after the Mac slept or
    /// changed networks.
    static let stale: TimeInterval = 300

    private let program: [String]
    private let pollInterval: Duration
    private let now: @Sendable () -> Date

    private struct Run {
        var process: Process
        /// Closing it ends the program (see `Wireproxy.guardScript`).
        var lifeline: FileHandle
        var folder: URL?
        var infoPort: Int
        var startedAt: Date
        var poll: Task<Void, Never>
    }
    private var run: Run?
    private var config: String?
    private var restart: Task<Void, Never>?
    private var failures = 0
    private var handshake: Date?
    private var error: String?
    private let output = LastLines()

    /// `program`: wireproxy and, in tests, arguments before its own.
    public init(program: [String], pollInterval: Duration = .seconds(5), now: @escaping @Sendable () -> Date = { .now }) {
        self.program = program
        self.pollInterval = pollInterval
        self.now = now
    }

    /// wireproxy in this app's bundle.
    public static var bundled: [String] {
        [Bundle.main.url(forAuxiliaryExecutable: "wireproxy")?.path ?? "/nonexistent/wireproxy"]
    }

    /// Runs wireproxy with this configuration; the same configuration again changes nothing.
    func start(_ config: String) {
        if self.config == config, run != nil || restart != nil { return }
        stop()
        self.config = config
        spawn()
    }

    func stop() {
        config = nil
        restart?.cancel()
        restart = nil
        end()
        failures = 0
        handshake = nil
        error = nil
    }

    func status() -> CloudTunnelStatus {
        guard config != nil else { return CloudTunnelStatus() }
        if let handshake, now().timeIntervalSince(handshake) < Self.handshakeFresh {
            return CloudTunnelStatus(state: .connected, lastHandshakeAt: handshake)
        }
        return CloudTunnelStatus(state: error == nil ? .connecting : .error, lastHandshakeAt: handshake, error: error)
    }

    /// For tests: the program's process id.
    var processID: Int32? { run?.process.processIdentifier }

    private func spawn() {
        guard let config else { return }
        // The configuration holds the private key: a folder only this user can read, gone again once
        // wireproxy has read it (its status page answering means it has).
        let folder = FileManager.default.temporaryDirectory.appending(path: "modlight-tunnel-\(UUID().uuidString)")
        let file = folder.appending(path: "wg.conf")
        guard let infoPort = Wireproxy.freePort() else { return failed("no free port") }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard FileManager.default.createFile(atPath: file.path, contents: Data(config.utf8), attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return failed(error.localizedDescription)
        }

        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Wireproxy.guardScript, "wireproxy"] + program + ["-c", file.path, "-i", "127.0.0.1:\(infoPort)"]
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        let input = Pipe()
        let log = Pipe()
        process.standardInput = input
        process.standardOutput = log
        process.standardError = log
        output.clear()
        log.fileHandleForReading.readabilityHandler = { [output] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { output.add(data) }
        }
        process.terminationHandler = { [weak self] ended in
            let (id, status) = (ended.processIdentifier, ended.terminationStatus)
            Task { await self?.stopped(id, status: status) }
        }
        do { try process.run() } catch {
            try? FileManager.default.removeItem(at: folder)
            return failed(error.localizedDescription)
        }
        let id = process.processIdentifier
        let interval = pollInterval
        let poll = Task { [weak self] in
            // Quick at first, so "Connected" does not wait for the next full round.
            for round in 0... {
                try? await Task.sleep(for: round < 10 ? min(interval, .milliseconds(500)) : interval)
                guard !Task.isCancelled, let self, await self.poll(id) else { return }
            }
        }
        run = Run(process: process, lifeline: input.fileHandleForWriting, folder: folder, infoPort: infoPort, startedAt: now(), poll: poll)
    }

    /// Ends the program without a restart.
    private func end() {
        guard let old = run else { return }
        run = nil
        old.poll.cancel()
        old.process.terminationHandler = nil
        try? old.lifeline.close()
        if let folder = old.folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func stopped(_ id: Int32, status: Int32) {
        guard run?.process.processIdentifier == id else { return }
        end()
        failed("wireproxy stopped (exit \(status)): \(output.last ?? "no output")")
    }

    /// Tries again after 1, 2, 4 … at most 60 seconds.
    private func failed(_ reason: String) {
        guard config != nil else { return }
        error = reason
        failures += 1
        let wait = min(60, 1 << min(failures - 1, 6))
        restart = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.respawn()
        }
    }

    private func respawn() {
        restart = nil
        spawn()
    }

    /// False once `id` is no longer the program to watch.
    private func poll(_ id: Int32) async -> Bool {
        guard let current = run, current.process.processIdentifier == id else { return false }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(current.infoPort)/metrics")!)
        request.timeoutInterval = 2
        let answer = try? await URLSession.shared.data(for: request)
        guard run?.process.processIdentifier == id else { return false }
        if let (data, response) = answer, (response as? HTTPURLResponse)?.statusCode == 200 {
            if let folder = current.folder {
                try? FileManager.default.removeItem(at: folder)
                run?.folder = nil
            }
            if let newest = Wireproxy.lastHandshake(String(decoding: data, as: UTF8.self)), newest > (handshake ?? .distantPast) {
                handshake = newest
                failures = 0
                error = nil
            }
        }
        if now().timeIntervalSince(max(handshake ?? .distantPast, current.startedAt)) > Self.stale {
            end()
            spawn()
            return false
        }
        return true
    }
}

/// The last thing a program said, kept for the error message.
private final class LastLines: @unchecked Sendable {
    private let lock = NSLock()
    private var line: String?

    var last: String? { lock.withLock { line } }
    func clear() { lock.withLock { line = nil } }
    func add(_ data: Data) {
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            // wireproxy logs every /metrics request; those say nothing.
            .filter { !$0.isEmpty && !$0.contains("Health metric request") }
        if let newest = lines.last { lock.withLock { line = String(newest.prefix(300)) } }
    }
}
