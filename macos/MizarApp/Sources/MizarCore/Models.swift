import Foundation

public enum EngineLifecycleState: Equatable {
    case stopped
    case starting
    case running
    case streaming(Int)
    case error(String)

    public var label: String {
        switch self {
        case .stopped: return "已停止"
        case .starting: return "启动中"
        case .running: return "运行中"
        case .streaming(let count): return count > 1 ? "串流中 (\(count))" : "串流中"
        case .error: return "异常"
        }
    }

    public var key: String {
        switch self {
        case .stopped: return "stopped"
        case .starting: return "starting"
        case .running: return "running"
        case .streaming: return "streaming"
        case .error: return "error"
        }
    }

    public var isActive: Bool {
        switch self {
        case .starting, .running, .streaming: return true
        case .stopped, .error: return false
        }
    }
}

public struct ActiveSessionInfo: Codable, Equatable, Identifiable {
    public let sessionId: String?
    public let clientName: String
    public let appName: String
    public let address: String
    public let transport: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let scale: Double
    public let bitrateKbps: Int
    public let startedAt: String?

    public var id: String {
        if let sessionId, !sessionId.isEmpty {
            return sessionId
        }
        return "\(transport)-\(address)-\(clientName)"
    }

    public var displayName: String {
        if !clientName.isEmpty { return clientName }
        if !appName.isEmpty { return appName }
        if !address.isEmpty { return address }
        return "未知设备"
    }

    public var transportLabel: String {
        switch transport.lowercased() {
        case "webrtc": return "Web /Play"
        case "moonlight", "rtsp": return "Moonlight"
        default: return transport.isEmpty ? "Stream" : transport
        }
    }

    public var bitrateText: String {
        guard bitrateKbps > 0 else { return "" }
        if bitrateKbps >= 1000 {
            let mbps = Double(bitrateKbps) / 1000.0
            return String(format: "%.1f Mbps", mbps)
        }
        return "\(bitrateKbps) kbps"
    }

    public var metadataLine: String {
        var parts: [String] = []
        if width > 0 && height > 0 {
            parts.append("\(width)×\(height)")
        }
        if fps > 0 {
            parts.append("\(fps) FPS")
        }
        if bitrateKbps > 0 {
            parts.append(bitrateText)
        } else if !appName.isEmpty && appName != displayName {
            parts.append(appName)
        }
        return parts.joined(separator: " · ")
    }

    public init(
        sessionId: String? = nil,
        clientName: String = "",
        appName: String = "",
        address: String = "",
        transport: String = "",
        width: Int = 0,
        height: Int = 0,
        fps: Int = 0,
        scale: Double = 1.0,
        bitrateKbps: Int = 0,
        startedAt: String? = nil
    ) {
        self.sessionId = sessionId
        self.clientName = clientName
        self.appName = appName
        self.address = address
        self.transport = transport
        self.width = width
        self.height = height
        self.fps = fps
        self.scale = scale
        self.bitrateKbps = bitrateKbps
        self.startedAt = startedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case clientName
        case appName
        case address
        case transport
        case type
        case width
        case height
        case fps
        case scale
        case bitrateKbps
        case startedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionId = try c.decodeIfPresent(String.self, forKey: .id)
        self.clientName = try c.decodeIfPresent(String.self, forKey: .clientName) ?? ""
        self.appName = try c.decodeIfPresent(String.self, forKey: .appName) ?? ""
        self.address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        let rawTransport = try c.decodeIfPresent(String.self, forKey: .transport)
        let rawType = try c.decodeIfPresent(String.self, forKey: .type)
        self.transport = rawTransport ?? rawType ?? ""
        self.width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        self.height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        self.fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? 0
        self.scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        self.bitrateKbps = try c.decodeIfPresent(Int.self, forKey: .bitrateKbps) ?? 0
        self.startedAt = try c.decodeIfPresent(String.self, forKey: .startedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(sessionId, forKey: .id)
        try c.encode(clientName, forKey: .clientName)
        try c.encode(appName, forKey: .appName)
        try c.encode(address, forKey: .address)
        try c.encode(transport, forKey: .transport)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(fps, forKey: .fps)
        try c.encode(scale, forKey: .scale)
        try c.encode(bitrateKbps, forKey: .bitrateKbps)
        try c.encodeIfPresent(startedAt, forKey: .startedAt)
    }
}

public struct PairedClientInfo: Codable, Equatable, Identifiable {
    public let uuid: String
    public let name: String

    public var id: String { uuid }

    public var displayName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名设备" : name
    }

    public init(uuid: String, name: String) {
        self.uuid = uuid
        self.name = name
    }
}

public struct EngineStatusPayload: Codable, Equatable {
    public let version: String
    public let hostName: String
    public let webPort: Int
    public let credentialsConfigured: Bool
    public let screenCaptureAllowed: Bool
    public let activeSessions: Int
    public let runningAppId: Int
    public let sessions: [ActiveSessionInfo]
    public let pairedClients: [PairedClientInfo]
    public let localAuthTokenPath: String?

    public init(
        version: String = "",
        hostName: String = Host.current().localizedName ?? "Mac",
        webPort: Int = 47990,
        credentialsConfigured: Bool = true,
        screenCaptureAllowed: Bool = true,
        activeSessions: Int = 0,
        runningAppId: Int = 0,
        sessions: [ActiveSessionInfo] = [],
        pairedClients: [PairedClientInfo] = [],
        localAuthTokenPath: String? = nil
    ) {
        self.version = version
        self.hostName = hostName
        self.webPort = webPort
        self.credentialsConfigured = credentialsConfigured
        self.screenCaptureAllowed = screenCaptureAllowed
        self.activeSessions = activeSessions
        self.runningAppId = runningAppId
        self.sessions = sessions
        self.pairedClients = pairedClients
        self.localAuthTokenPath = localAuthTokenPath
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case hostName
        case webPort
        case credentialsConfigured
        case screenCaptureAllowed
        case activeSessions
        case activeSessionsSnake = "active_sessions"
        case runningAppId
        case sessions
        case pairedClients
        case localAuthTokenPathSnake = "local_auth_token_path"
        case localAuthTokenPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        self.hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? (Host.current().localizedName ?? "Mac")
        self.webPort = try c.decodeIfPresent(Int.self, forKey: .webPort) ?? 47990
        self.credentialsConfigured = try c.decodeIfPresent(Bool.self, forKey: .credentialsConfigured) ?? true
        self.screenCaptureAllowed = try c.decodeIfPresent(Bool.self, forKey: .screenCaptureAllowed) ?? true
        self.runningAppId = try c.decodeIfPresent(Int.self, forKey: .runningAppId) ?? 0
        self.pairedClients = try c.decodeIfPresent([PairedClientInfo].self, forKey: .pairedClients) ?? []

        let snakeToken = try c.decodeIfPresent(String.self, forKey: .localAuthTokenPathSnake)
        let camelToken = try c.decodeIfPresent(String.self, forKey: .localAuthTokenPath)
        self.localAuthTokenPath = snakeToken ?? camelToken

        // Prefer `active_sessions` array when present, otherwise `sessions`.
        let parsedSnakeSessions = (try? c.decodeIfPresent([ActiveSessionInfo].self, forKey: .activeSessionsSnake)) ?? nil
        let parsedCamelSessions = (try? c.decodeIfPresent([ActiveSessionInfo].self, forKey: .sessions)) ?? nil
        if let snakeList = parsedSnakeSessions, !snakeList.isEmpty {
            self.sessions = snakeList
        } else if let camelList = parsedCamelSessions {
            self.sessions = camelList
        } else {
            self.sessions = parsedSnakeSessions ?? []
        }

        if let count = try? c.decodeIfPresent(Int.self, forKey: .activeSessions) {
            self.activeSessions = count
        } else if let countSnake = try? c.decodeIfPresent(Int.self, forKey: .activeSessionsSnake) {
            self.activeSessions = countSnake
        } else {
            self.activeSessions = self.sessions.count
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(hostName, forKey: .hostName)
        try c.encode(webPort, forKey: .webPort)
        try c.encode(credentialsConfigured, forKey: .credentialsConfigured)
        try c.encode(screenCaptureAllowed, forKey: .screenCaptureAllowed)
        try c.encode(activeSessions, forKey: .activeSessions)
        try c.encode(runningAppId, forKey: .runningAppId)
        try c.encode(sessions, forKey: .sessions)
        try c.encode(pairedClients, forKey: .pairedClients)
        try c.encodeIfPresent(localAuthTokenPath, forKey: .localAuthTokenPathSnake)
    }
}

public struct ControlResponse<T: Decodable>: Decodable {
    public let ok: Bool
    public let data: T?
    public let error: String?
}

public struct DisconnectResult: Codable, Equatable {
    public let disconnected: Int
}

public struct PinResult: Codable, Equatable {
    public let paired: Bool
}

public struct UnpairResult: Codable, Equatable {
    public let unpaired: Bool
}

public struct CredentialsSetupResult: Codable, Equatable {
    public let credentialsConfigured: Bool
}

public struct EmptyResult: Codable, Equatable {}

public enum NetworkEndpointKind: String, Equatable, CaseIterable {
    case lan = "局域网"
    case tailscale = "Tailscale / VPN"

    public var key: String {
        switch self {
        case .lan: return "lan"
        case .tailscale: return "tailscale"
        }
    }

    public var priority: Int {
        switch self {
        case .lan: return 0
        case .tailscale: return 1
        }
    }
}

public struct NetworkEndpoint: Equatable, Identifiable {
    public let interfaceName: String
    public let address: String
    public let kind: NetworkEndpointKind

    public var id: String { "\(interfaceName)-\(address)" }

    public func playURL(port: Int) -> String {
        "https://\(address):\(port)/play"
    }

    public func adminURL(port: Int) -> String {
        "https://\(address):\(port)"
    }

    public func bridgeDictionary(port: Int, isPrimary: Bool) -> [String: Any] {
        [
            "interfaceName": interfaceName,
            "address": address,
            "kind": kind.key,
            "kindLabel": kind.rawValue,
            "adminUrl": adminURL(port: port),
            "playUrl": playURL(port: port),
            "isPrimary": isPrimary
        ]
    }
}

public struct PermissionSnapshot: Equatable {
    public let screenRecording: Bool
    public let accessibility: Bool
    public let systemAudio: Bool
    public let microphoneGranted: Bool

    public var coreReady: Bool {
        screenRecording && accessibility
    }

    public init(
        screenRecording: Bool,
        accessibility: Bool,
        systemAudio: Bool? = nil,
        microphoneGranted: Bool
    ) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.systemAudio = systemAudio ?? screenRecording
        self.microphoneGranted = microphoneGranted
    }

    public func bridgeDictionary(coreScreenCaptureAllowed: Bool?) -> [String: Any] {
        var dict: [String: Any] = [
            "screenRecording": screenRecording,
            "accessibility": accessibility,
            "systemAudio": systemAudio,
            "microphone": microphoneGranted,
            "coreReady": coreReady
        ]
        if let allowed = coreScreenCaptureAllowed {
            dict["coreCaptureAllowed"] = allowed
        }
        return dict
    }
}

public struct MizarHostEvent {
    public let type: String
    public let data: [String: Any]

    public init(type: String, data: [String: Any]) {
        self.type = type
        self.data = data
    }
}

public struct RestartBackoffPolicy {
    public let maxRapidRestarts: Int
    public let resetWindowSeconds: TimeInterval
    public let baseDelaySeconds: TimeInterval

    public init(
        maxRapidRestarts: Int = 3,
        resetWindowSeconds: TimeInterval = 60,
        baseDelaySeconds: TimeInterval = 1.0
    ) {
        self.maxRapidRestarts = maxRapidRestarts
        self.resetWindowSeconds = resetWindowSeconds
        self.baseDelaySeconds = baseDelaySeconds
    }

    public func delayForAttempt(_ attempt: Int) -> TimeInterval? {
        guard attempt > 0, attempt <= maxRapidRestarts else {
            return nil
        }
        return baseDelaySeconds * pow(2.0, Double(attempt - 1))
    }
}
