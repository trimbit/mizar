import Darwin
import Foundation

public enum ControlSocketError: LocalizedError {
    case invalidPath
    case socketCreateFailed(Int32)
    case connectFailed(Int32)
    case sendFailed(Int32)
    case receiveFailed(Int32)
    case emptyResponse
    case remoteError(String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath:
            return "本机控制通道路径无效"
        case .socketCreateFailed(let code):
            return "创建本机通信通道失败 (errno \(code))"
        case .connectFailed(let code):
            return "无法连接到 Mizar 核心服务 (errno \(code))"
        case .sendFailed(let code):
            return "发送控制指令失败 (errno \(code))"
        case .receiveFailed(let code):
            return "读取核心服务响应失败 (errno \(code))"
        case .emptyResponse:
            return "核心服务未返回响应"
        case .remoteError(let msg):
            return msg
        case .decodingFailed(let msg):
            return "解析核心服务响应失败: \(msg)"
        }
    }
}

public final class ControlSocketClient: @unchecked Sendable {
    public let socketPath: String
    private let timeoutSeconds: Int

    public init(socketPath: String, timeoutSeconds: Int = 2) {
        self.socketPath = socketPath
        self.timeoutSeconds = timeoutSeconds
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

    public func request<T: Decodable>(_ object: [String: Any], as type: T.Type) throws -> T {
        let raw = try sendRawJSON(object)
        let envelope: ControlResponse<T>
        do {
            envelope = try JSONDecoder().decode(ControlResponse<T>.self, from: raw)
        } catch {
            throw ControlSocketError.decodingFailed(error.localizedDescription)
        }
        guard envelope.ok else {
            throw ControlSocketError.remoteError(envelope.error ?? "操作失败")
        }
        guard let data = envelope.data else {
            throw ControlSocketError.decodingFailed("响应缺少 data 字段")
        }
        return data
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

    public func requestShutdown() throws {
        _ = try request(["cmd": "shutdown"], as: [String: Bool].self)
    }
}
