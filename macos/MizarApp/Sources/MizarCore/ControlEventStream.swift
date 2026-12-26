import Darwin
import Foundation

// MARK: - Control Event Stream Protocol & Messages

public enum ControlStreamEvent: Sendable {
    case subscribed(SubscribeResult)
    case state(stateSeq: UInt64, payload: EngineStatusPayload)
    case telemetry(stateSeq: UInt64, payload: ControlTelemetryPayload)
    case permissionRevoked(stateSeq: UInt64, payload: PermissionRevokedPayload)
    case pong(stateSeq: UInt64)
    case telemetryToggled(Bool)
    case connectionError(ControlSocketError)
}

public protocol ControlEventStreaming: AnyObject, Sendable {
    func start(
        initialTelemetry: Bool,
        onEvent: @escaping @Sendable (ControlStreamEvent) -> Void
    )
    func setTelemetry(_ enabled: Bool)
    func stop()
}

public typealias ControlEventStreamFactory = @Sendable (
    _ socketPath: String,
    _ policy: EngineHealthPolicy
) -> ControlEventStreaming

// MARK: - NDJSON Wire Message Decoding

public enum ControlWireLine: Equatable, Sendable {
    case reply(id: String?, ok: Bool, raw: Data)
    case stateEvent(stateSeq: UInt64, payload: EngineStatusPayload)
    case telemetryEvent(stateSeq: UInt64, payload: ControlTelemetryPayload)
    case permissionRevokedEvent(stateSeq: UInt64, payload: PermissionRevokedPayload)
    case unknownEvent(name: String, stateSeq: UInt64)
}

public enum ControlStreamCodec {
    private struct EventEnvelopeHeader: Decodable {
        let event: String
        let stateSeq: UInt64

        private enum CodingKeys: String, CodingKey {
            case event
            case stateSeq = "state_seq"
        }
    }

    private struct TypedEventEnvelope<T: Decodable>: Decodable {
        let event: String
        let stateSeq: UInt64
        let data: T

        private enum CodingKeys: String, CodingKey {
            case event
            case stateSeq = "state_seq"
            case data
        }
    }

    private struct ReplyProbe: Decodable {
        let ok: Bool
        let id: FlexibleID?

        enum FlexibleID: Decodable {
            case string(String)
            case int(Int64)

            var stringValue: String {
                switch self {
                case .string(let s): return s
                case .int(let n): return String(n)
                }
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let str = try? container.decode(String.self) {
                    self = .string(str)
                } else if let num = try? container.decode(Int64.self) {
                    self = .int(num)
                } else {
                    throw DecodingError.typeMismatch(
                        String.self,
                        DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "id must be string or int")
                    )
                }
            }
        }
    }

    public static func decodeLine(_ raw: Data) throws -> ControlWireLine {
        guard !raw.isEmpty else {
            throw ControlSocketError.emptyResponse
        }

        let decoder = JSONDecoder()

        // Server discriminator: push events always contain "event" (and never "ok").
        if let header = try? decoder.decode(EventEnvelopeHeader.self, from: raw) {
            do {
                switch header.event {
                case "state":
                    let env = try decoder.decode(TypedEventEnvelope<EngineStatusPayload>.self, from: raw)
                    return .stateEvent(stateSeq: env.stateSeq, payload: env.data)
                case "telemetry":
                    let env = try decoder.decode(TypedEventEnvelope<ControlTelemetryPayload>.self, from: raw)
                    return .telemetryEvent(stateSeq: env.stateSeq, payload: env.data)
                case "permissionRevoked":
                    let env = try decoder.decode(TypedEventEnvelope<PermissionRevokedPayload>.self, from: raw)
                    return .permissionRevokedEvent(stateSeq: env.stateSeq, payload: env.data)
                default:
                    return .unknownEvent(name: header.event, stateSeq: header.stateSeq)
                }
            } catch let err as DecodingError {
                throw ControlSocketError.contractViolation("event '\(header.event)': \(ControlSocketClient.describeDecodingError(err))")
            } catch {
                throw ControlSocketError.contractViolation("event '\(header.event)': \(error.localizedDescription)")
            }
        }

        // Otherwise it must be a command reply with "ok".
        do {
            let reply = try decoder.decode(ReplyProbe.self, from: raw)
            return .reply(id: reply.id?.stringValue, ok: reply.ok, raw: raw)
        } catch let err as DecodingError {
            throw ControlSocketError.contractViolation(ControlSocketClient.describeDecodingError(err))
        } catch {
            throw ControlSocketError.contractViolation(error.localizedDescription)
        }
    }
}

// MARK: - Persistent Duplex Unix Socket Event Stream

/// Persistent Unix domain socket NDJSON event stream client.
///
/// Uses `poll(2)` + a self-pipe wakeup channel so idle periods consume zero CPU/timers
/// (waking only for incoming events, UI telemetry toggles, stop, or the low-frequency 15s keepalive).
public final class UnixControlEventStream: ControlEventStreaming, @unchecked Sendable {
    private let socketPath: String
    private let policy: EngineHealthPolicy

    private let lock = NSLock()
    private var started = false
    private var stopped = false
    private var desiredTelemetry = false
    private var wakeReadFd: Int32 = -1
    private var wakeWriteFd: Int32 = -1
    private var onEvent: (@Sendable (ControlStreamEvent) -> Void)?
    private var workerThread: Thread?

    private static let maxLineBytes = 256 * 1024

    public init(socketPath: String, policy: EngineHealthPolicy = EngineHealthPolicy()) {
        self.socketPath = socketPath
        self.policy = policy
    }

    public func start(
        initialTelemetry: Bool,
        onEvent: @escaping @Sendable (ControlStreamEvent) -> Void
    ) {
        lock.lock()
        guard !started, !stopped else {
            lock.unlock()
            return
        }
        started = true
        desiredTelemetry = initialTelemetry
        self.onEvent = onEvent

        var fds: [Int32] = [-1, -1]
        if pipe(&fds) == 0 {
            _ = fcntl(fds[0], F_SETFL, O_NONBLOCK)
            _ = fcntl(fds[1], F_SETFL, O_NONBLOCK)
            _ = fcntl(fds[0], F_SETFD, FD_CLOEXEC)
            _ = fcntl(fds[1], F_SETFD, FD_CLOEXEC)
            _ = fcntl(fds[1], F_SETNOSIGPIPE, 1)
            wakeReadFd = fds[0]
            wakeWriteFd = fds[1]
        }
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.runLoop()
        }
        thread.name = "io.github.trimbit.mizar.control-stream"
        thread.qualityOfService = .utility

        lock.lock()
        workerThread = thread
        lock.unlock()

        thread.start()
    }

    public func setTelemetry(_ enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard desiredTelemetry != enabled else { return }
        desiredTelemetry = enabled
        wakeWorkerLocked()
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        onEvent = nil
        wakeWorkerLocked()
    }

    /// Writes while holding `lock`. The worker closes the pipe when it exits, and the descriptor could then
    /// already belong to another file. The pipe is non-blocking, so this never waits.
    private func wakeWorkerLocked() {
        guard wakeWriteFd >= 0 else { return }
        var byte: UInt8 = 1
        _ = Darwin.write(wakeWriteFd, &byte, 1)
    }

    deinit {
        stop()
        closeWakePipe()
    }

    // MARK: - Private I/O Loop

    /// Seconds that neither a clock change nor system sleep can move.
    private static func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func isStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func currentDesiredTelemetry() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return desiredTelemetry
    }

    private func emit(_ event: ControlStreamEvent) {
        lock.lock()
        let handler = stopped ? nil : onEvent
        lock.unlock()
        handler?(event)
    }

    private func wakeFdForPoll() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return wakeReadFd
    }

    private func drainWakePipe() {
        let fd = wakeFdForPoll()
        guard fd >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 64)
        while Darwin.read(fd, &buf, buf.count) > 0 {}
    }

    private func closeWakePipe() {
        lock.lock()
        let r = wakeReadFd
        let w = wakeWriteFd
        wakeReadFd = -1
        wakeWriteFd = -1
        lock.unlock()
        if r >= 0 { Darwin.close(r) }
        if w >= 0 { Darwin.close(w) }
    }

    private func sleepInterruptibly(seconds: TimeInterval) {
        let deadline = Self.now() + seconds
        while !isStopped() {
            let remaining = deadline - Self.now()
            if remaining <= 0 { return }
            let wakeFd = wakeFdForPoll()
            if wakeFd < 0 {
                Thread.sleep(forTimeInterval: min(remaining, 0.05))
                continue
            }
            var pfd = pollfd(fd: wakeFd, events: Int16(POLLIN), revents: 0)
            let timeoutMs = max(1, Int32(min(remaining * 1000.0, Double(Int32.max))))
            let rc = poll(&pfd, 1, timeoutMs)
            if rc > 0 {
                drainWakePipe()
                if isStopped() { return }
            }
        }
    }

    private func runLoop() {
        defer { closeWakePipe() }
        var reconnectDelay = policy.reconnectInitialDelaySeconds

        while !isStopped() {
            let outcome = runSingleSession()
            if isStopped() { break }

            switch outcome {
            case .cleanStop:
                return
            case .fallbackOneShotCompleted(let delay):
                reconnectDelay = policy.reconnectInitialDelaySeconds
                sleepInterruptibly(seconds: delay)
            case .disconnected(let error, let hadSubscribed):
                if hadSubscribed {
                    reconnectDelay = policy.reconnectInitialDelaySeconds
                }
                emit(.connectionError(error))
                sleepInterruptibly(seconds: reconnectDelay)
                reconnectDelay = min(reconnectDelay * 2.0, policy.reconnectMaxDelaySeconds)
            }
        }
    }

    private enum SessionOutcome {
        case cleanStop
        case fallbackOneShotCompleted(TimeInterval)
        case disconnected(ControlSocketError, hadSubscribed: Bool)
    }

    private func runSingleSession() -> SessionOutcome {
        let fd: Int32
        do {
            fd = try connectSocket()
        } catch let err as ControlSocketError {
            return .disconnected(err, hadSubscribed: false)
        } catch {
            return .disconnected(.contractViolation(error.localizedDescription), hadSubscribed: false)
        }
        defer { Darwin.close(fd) }

        var requestSeq: UInt64 = 0
        func nextRequestId(_ prefix: String) -> String {
            requestSeq += 1
            return "\(prefix)-\(requestSeq)"
        }

        let initialTelemetry = currentDesiredTelemetry()
        let subscribeId = nextRequestId("sub")
        do {
            try sendJSONLine(fd: fd, object: [
                "cmd": "subscribe",
                "telemetry": initialTelemetry,
                "id": subscribeId
            ])
        } catch let err as ControlSocketError {
            return .disconnected(err, hadSubscribed: false)
        } catch {
            return .disconnected(.sendFailed(EIO), hadSubscribed: false)
        }

        var readBuffer = Data()
        var pendingCommands: [String: PendingCommandKind] = [subscribeId: .subscribe]
        var subscribed = false
        var activeTelemetry = initialTelemetry
        var latestTelemetryRequestId: String?
        var lastActivity = Self.now()
        var awaitingPongDeadline: TimeInterval?

        while !isStopped() {
            // Check pending keepalive timeout.
            if let pongDeadline = awaitingPongDeadline, Self.now() >= pongDeadline {
                return .disconnected(.receiveFailed(ETIMEDOUT), hadSubscribed: subscribed)
            }

            // If subscribed and telemetry preference changed, send set_telemetry immediately.
            if subscribed {
                let desired = currentDesiredTelemetry()
                if desired != activeTelemetry {
                    let reqId = nextRequestId("tel")
                    do {
                        try sendJSONLine(fd: fd, object: [
                            "cmd": "set_telemetry",
                            "telemetry": desired,
                            "id": reqId
                        ])
                        activeTelemetry = desired
                        latestTelemetryRequestId = reqId
                        pendingCommands[reqId] = .setTelemetry(desired)
                        lastActivity = Self.now()
                    } catch let err as ControlSocketError {
                        return .disconnected(err, hadSubscribed: subscribed)
                    } catch {
                        return .disconnected(.sendFailed(EIO), hadSubscribed: subscribed)
                    }
                }
            }

            // Compute next poll timeout.
            let now = Self.now()
            let nextTimeout: TimeInterval
            if !subscribed {
                nextTimeout = max(0.05, policy.keepaliveTimeoutSeconds - (now - lastActivity))
                if now - lastActivity >= policy.keepaliveTimeoutSeconds {
                    return .disconnected(.receiveFailed(ETIMEDOUT), hadSubscribed: false)
                }
            } else if let pongDeadline = awaitingPongDeadline {
                nextTimeout = max(0.05, pongDeadline - now)
            } else {
                let sinceActivity = now - lastActivity
                if sinceActivity >= policy.keepaliveIntervalSeconds {
                    let pingId = nextRequestId("ping")
                    do {
                        try sendJSONLine(fd: fd, object: ["cmd": "ping", "id": pingId])
                        pendingCommands[pingId] = .ping
                        let pingSentAt = Self.now()
                        lastActivity = pingSentAt
                        awaitingPongDeadline = pingSentAt + policy.keepaliveTimeoutSeconds
                        nextTimeout = policy.keepaliveTimeoutSeconds
                    } catch let err as ControlSocketError {
                        return .disconnected(err, hadSubscribed: subscribed)
                    } catch {
                        return .disconnected(.sendFailed(EIO), hadSubscribed: subscribed)
                    }
                } else {
                    nextTimeout = max(0.05, policy.keepaliveIntervalSeconds - sinceActivity)
                }
            }

            let wakeFd = wakeFdForPoll()
            var pfds: [pollfd] = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0)]
            if wakeFd >= 0 {
                pfds.append(pollfd(fd: wakeFd, events: Int16(POLLIN), revents: 0))
            }
            let timeoutMs = max(1, Int32(min(nextTimeout * 1000.0, Double(Int32.max))))
            let rc = poll(&pfds, nfds_t(pfds.count), timeoutMs)
            if rc < 0 {
                if errno == EINTR { continue }
                return .disconnected(.receiveFailed(errno), hadSubscribed: subscribed)
            }
            if rc == 0 {
                continue
            }

            if pfds.count > 1 && (pfds[1].revents & Int16(POLLIN)) != 0 {
                drainWakePipe()
                if isStopped() {
                    if subscribed {
                        _ = try? sendJSONLine(fd: fd, object: ["cmd": "unsubscribe"])
                    }
                    return .cleanStop
                }
            }

            let sockEvents = pfds[0].revents
            if (sockEvents & Int16(POLLERR | POLLNVAL)) != 0 {
                return .disconnected(.receiveFailed(ECONNRESET), hadSubscribed: subscribed)
            }

            if (sockEvents & Int16(POLLIN | POLLHUP)) != 0 {
                var chunk = [UInt8](repeating: 0, count: 4096)
                let n = Darwin.recv(fd, &chunk, chunk.count, 0)
                if n < 0 {
                    if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
                        continue
                    }
                    return .disconnected(.receiveFailed(errno), hadSubscribed: subscribed)
                }
                if n == 0 {
                    return .disconnected(.emptyResponse, hadSubscribed: subscribed)
                }
                readBuffer.append(chunk, count: n)
                lastActivity = Self.now()

                if readBuffer.count > Self.maxLineBytes && !readBuffer.contains(0x0A) {
                    return .disconnected(.contractViolation("event line exceeded maximum length"), hadSubscribed: subscribed)
                }

                while let nl = readBuffer.firstIndex(of: 0x0A) {
                    let lineData = Data(readBuffer.prefix(upTo: nl))
                    readBuffer.removeSubrange(readBuffer.startIndex...nl)
                    if lineData.isEmpty { continue }

                    let decoded: ControlWireLine
                    do {
                        decoded = try ControlStreamCodec.decodeLine(lineData)
                    } catch let err as ControlSocketError {
                        return .disconnected(err, hadSubscribed: subscribed)
                    } catch {
                        return .disconnected(.contractViolation(error.localizedDescription), hadSubscribed: subscribed)
                    }

                    switch decoded {
                    case .stateEvent(let seq, let payload):
                        emit(.state(stateSeq: seq, payload: payload))

                    case .telemetryEvent(let seq, let payload):
                        emit(.telemetry(stateSeq: seq, payload: payload))

                    case .permissionRevokedEvent(let seq, let payload):
                        emit(.permissionRevoked(stateSeq: seq, payload: payload))

                    case .unknownEvent:
                        break

                    case .reply(let id, _, let raw):
                        let kind = id.flatMap { pendingCommands.removeValue(forKey: $0) }
                        switch kind {
                        case .subscribe:
                            do {
                                let result = try ControlSocketClient.decodeEnvelope(raw, as: SubscribeResult.self)
                                subscribed = result.subscribed
                                activeTelemetry = result.telemetry
                                emit(.subscribed(result))
                            } catch let err as ControlSocketError {
                                // Backwards-compatible fallback for legacy servers / mock scripts
                                // that do not implement `subscribe` yet.
                                if case .remoteError(let code, _) = err, code == "unknown_command" {
                                    if let fallbackStatus = try? ControlSocketClient(socketPath: socketPath).fetchStatus() {
                                        emit(.state(stateSeq: 0, payload: fallbackStatus))
                                        return .fallbackOneShotCompleted(policy.steadyPollInterval)
                                    }
                                }
                                return .disconnected(err, hadSubscribed: subscribed)
                            } catch {
                                return .disconnected(.contractViolation(error.localizedDescription), hadSubscribed: subscribed)
                            }

                        case nil where !subscribed:
                            do {
                                let result = try ControlSocketClient.decodeEnvelope(raw, as: SubscribeResult.self)
                                subscribed = result.subscribed
                                activeTelemetry = result.telemetry
                                emit(.subscribed(result))
                            } catch let err as ControlSocketError {
                                if case .remoteError(let code, _) = err, code == "unknown_command" {
                                    if let fallbackStatus = try? ControlSocketClient(socketPath: socketPath).fetchStatus() {
                                        emit(.state(stateSeq: 0, payload: fallbackStatus))
                                        return .fallbackOneShotCompleted(policy.steadyPollInterval)
                                    }
                                }
                                return .disconnected(err, hadSubscribed: subscribed)
                            } catch {
                                return .disconnected(.contractViolation(error.localizedDescription), hadSubscribed: subscribed)
                            }

                        case .setTelemetry:
                            if let result = try? ControlSocketClient.decodeEnvelope(raw, as: SetTelemetryResult.self) {
                                if id == nil || id == latestTelemetryRequestId {
                                    activeTelemetry = result.telemetry
                                    latestTelemetryRequestId = nil
                                }
                                emit(.telemetryToggled(result.telemetry))
                            }

                        case .ping:
                            do {
                                let result = try ControlSocketClient.decodeEnvelope(raw, as: PongResult.self)
                                awaitingPongDeadline = nil
                                emit(.pong(stateSeq: result.stateSeq))
                            } catch let err as ControlSocketError {
                                return .disconnected(err, hadSubscribed: subscribed)
                            } catch {
                                return .disconnected(.contractViolation(error.localizedDescription), hadSubscribed: subscribed)
                            }

                        case nil:
                            // Unmatched reply when already subscribed (e.g., pong without id).
                            if awaitingPongDeadline != nil,
                               let result = try? ControlSocketClient.decodeEnvelope(raw, as: PongResult.self) {
                                awaitingPongDeadline = nil
                                emit(.pong(stateSeq: result.stateSeq))
                            }
                        }
                    }
                }
            }
        }

        return .cleanStop
    }

    private enum PendingCommandKind {
        case subscribe
        case setTelemetry(Bool)
        case ping
    }

    private func connectSocket() throws -> Int32 {
        guard !socketPath.isEmpty else {
            throw ControlSocketError.invalidPath
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            throw ControlSocketError.invalidPath
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
            }
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ControlSocketError.socketCreateFailed(errno)
        }

        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        var tv = timeval(tv_sec: 2, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let connectRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectRC == 0 else {
            let err = errno
            Darwin.close(fd)
            throw ControlSocketError.connectFailed(err)
        }

        let currentFlags = fcntl(fd, F_GETFL, 0)
        if currentFlags >= 0 {
            _ = fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)
        }

        return fd
    }

    private func sendJSONLine(fd: Int32, object: [String: Any]) throws {
        var payload = try JSONSerialization.data(withJSONObject: object, options: [])
        payload.append(0x0A)

        try payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < payload.count {
                let n = Darwin.send(fd, base.advanced(by: totalSent), payload.count - totalSent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                        let rc = poll(&pfd, 1, 2000)
                        if rc <= 0 {
                            throw ControlSocketError.sendFailed(ETIMEDOUT)
                        }
                        continue
                    }
                    throw ControlSocketError.sendFailed(errno)
                }
                if n == 0 {
                    throw ControlSocketError.sendFailed(EPIPE)
                }
                totalSent += n
            }
        }
    }
}
