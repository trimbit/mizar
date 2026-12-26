import Darwin
import Foundation

public enum ControlSocketError: LocalizedError, Equatable, Sendable {
    case invalidPath
    case socketCreateFailed(Int32)
    case connectFailed(Int32)
    case sendFailed(Int32)
    case receiveFailed(Int32)
    case emptyResponse
    case remoteError(code: String, message: String)
    case contractViolation(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath:
            return MizarStrings.text("Invalid local control socket path")
        case .socketCreateFailed(let code):
            return MizarStrings.text("Couldn’t create the control socket (errno %@)", "\(code)")
        case .connectFailed(let code):
            return MizarStrings.text("Couldn’t connect to Mizar Core (errno %@)", "\(code)")
        case .sendFailed(let code):
            return MizarStrings.text("Couldn’t send the control request (errno %@)", "\(code)")
        case .receiveFailed(let code):
            return MizarStrings.text("Couldn’t read the core response (errno %@)", "\(code)")
        case .emptyResponse:
            return MizarStrings.text("No response from the core")
        case .remoteError(let code, let message):
            return "[\(code)] \(message)"
        case .contractViolation(let detail):
            return MizarStrings.text("Unexpected control protocol response (%@)", "\(detail)")
        }
    }
}

public enum SocketOccupationStatus: Equatable, Sendable {
    case available
    case occupiedByLiveCore(pid: Int32, instanceId: String)
    case occupiedByUnknownProcess
    case nonSocketPath
}

public protocol ControlTransport: Sendable {
    func fetchStatus() throws -> EngineStatusPayload
    func pairWithPin(_ pin: String, name: String) throws -> PinResult
    func setupInitialCredentials(username: String, password: String) throws -> CredentialsSetupResult
    func disconnectAll() throws -> DisconnectResult
    func unpair(uuid: String) throws -> UnpairResult
    func requestRestart() throws -> RestartResult
    func requestShutdown() throws -> ShutdownResult
    func probeSocketOccupation() -> SocketOccupationStatus
}

public final class ControlSocketClient: ControlTransport, @unchecked Sendable {
    public let socketPath: String
    private let timeoutSeconds: Int

    public init(socketPath: String, timeoutSeconds: Int = 2) {
        self.socketPath = socketPath
        self.timeoutSeconds = max(1, timeoutSeconds)
    }

    public func sendRawJSON(_ requestObject: [String: Any]) throws -> Data {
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

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ControlSocketError.socketCreateFailed(errno)
        }
        defer { close(fd) }

        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let connectRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectRC == 0 else {
            throw ControlSocketError.connectFailed(errno)
        }

        var payload = try JSONSerialization.data(withJSONObject: requestObject, options: [])
        payload.append(0x0A) // '\n'

        try payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < payload.count {
                let n = send(fd, base.advanced(by: totalSent), payload.count - totalSent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw ControlSocketError.sendFailed(errno)
                }
                if n == 0 {
                    throw ControlSocketError.sendFailed(EPIPE)
                }
                totalSent += n
            }
        }

        var responseData = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while responseData.count < 65536 {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                throw ControlSocketError.receiveFailed(errno)
            }
            if n == 0 {
                break
            }
            responseData.append(buffer, count: n)
            if responseData.contains(0x0A) {
                break
            }
        }

        if let nlIndex = responseData.firstIndex(of: 0x0A) {
            responseData = responseData.prefix(upTo: nlIndex)
        }

        guard !responseData.isEmpty else {
            throw ControlSocketError.emptyResponse
        }
        return responseData
    }

    public static func decodeEnvelope<T: Decodable>(_ raw: Data, as type: T.Type) throws -> T {
        let envelope: ControlResponse<T>
        do {
            envelope = try JSONDecoder().decode(ControlResponse<T>.self, from: raw)
        } catch let err as DecodingError {
            throw ControlSocketError.contractViolation(describeDecodingError(err))
        } catch {
            throw ControlSocketError.contractViolation(error.localizedDescription)
        }

        if envelope.ok {
            guard let data = envelope.data else {
                throw ControlSocketError.contractViolation("ok=true response is missing required 'data' object")
            }
            return data
        }

        guard let remoteErr = envelope.error else {
            throw ControlSocketError.contractViolation("ok=false response is missing required 'error' object {code, message}")
        }
        throw ControlSocketError.remoteError(code: remoteErr.code, message: remoteErr.message)
    }

    public func request<T: Decodable>(_ object: [String: Any], as type: T.Type) throws -> T {
        let raw = try sendRawJSON(object)
        return try Self.decodeEnvelope(raw, as: type)
    }

    public func fetchStatus() throws -> EngineStatusPayload {
        try request(["cmd": "status"], as: EngineStatusPayload.self)
    }

    public func pairWithPin(_ pin: String, name: String) throws -> PinResult {
        try request(["cmd": "pin", "pin": pin, "name": name], as: PinResult.self)
    }

    public func setupInitialCredentials(username: String, password: String) throws -> CredentialsSetupResult {
        try request(
            ["cmd": "setup_credentials", "username": username, "password": password],
            as: CredentialsSetupResult.self
        )
    }

    public func disconnectAll() throws -> DisconnectResult {
        try request(["cmd": "disconnect_all"], as: DisconnectResult.self)
    }

    public func unpair(uuid: String) throws -> UnpairResult {
        try request(["cmd": "unpair", "uuid": uuid], as: UnpairResult.self)
    }

    public func requestRestart() throws -> RestartResult {
        try request(["cmd": "restart"], as: RestartResult.self)
    }

    public func requestShutdown() throws -> ShutdownResult {
        try request(["cmd": "shutdown"], as: ShutdownResult.self)
    }

    public func ping() throws -> PongResult {
        try request(["cmd": "ping"], as: PongResult.self)
    }

    public func probeSocketOccupation() -> SocketOccupationStatus {
        guard !socketPath.isEmpty else { return .available }

        var st = stat()
        if lstat(socketPath, &st) != 0 {
            return errno == ENOENT ? .available : .nonSocketPath
        }
        if (st.st_mode & S_IFMT) != S_IFSOCK {
            return .nonSocketPath
        }

        do {
            let status = try fetchStatus()
            return .occupiedByLiveCore(pid: status.pid, instanceId: status.instanceId)
        } catch let err as ControlSocketError {
            switch err {
            case .connectFailed(let code) where code == ECONNREFUSED || code == ENOENT:
                return .available
            case .connectFailed:
                return .occupiedByUnknownProcess
            case .invalidPath, .socketCreateFailed:
                return .available
            case .sendFailed, .receiveFailed, .emptyResponse, .remoteError, .contractViolation:
                return .occupiedByUnknownProcess
            }
        } catch {
            return .occupiedByUnknownProcess
        }
    }

    internal static func describeDecodingError(_ error: DecodingError) -> String {
        func formatPath(_ path: [CodingKey]) -> String {
            let joined = path.map(\.stringValue).joined(separator: ".")
            return joined.isEmpty ? "<root>" : joined
        }

        switch error {
        case .keyNotFound(let key, let ctx):
            let prefix = formatPath(ctx.codingPath)
            let field = prefix == "<root>" ? key.stringValue : "\(prefix).\(key.stringValue)"
            return "missing required field '\(field)'"
        case .typeMismatch(let expected, let ctx):
            return "type mismatch at '\(formatPath(ctx.codingPath))' (expected \(expected))"
        case .valueNotFound(let expected, let ctx):
            return "null value at '\(formatPath(ctx.codingPath))' (expected \(expected))"
        case .dataCorrupted(let ctx):
            return "invalid value at '\(formatPath(ctx.codingPath))': \(ctx.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }
}
