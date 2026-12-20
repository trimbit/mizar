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

    public var isActive: Bool {
        switch self {
        case .starting, .running, .streaming: return true
        case .stopped, .error: return false
        }
    }
}

public struct ActiveSessionInfo: Codable, Equatable, Identifiable {
    public let clientName: String
    public let address: String
    public let transport: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let scale: Double
    public let bitrateKbps: Int

    public var id: String {
        "\(transport)-\(address)-\(clientName)"
    }

    public var displayName: String {
        clientName.isEmpty ? (address.isEmpty ? "未知设备" : address) : clientName
    }

    public var transportLabel: String {
        switch transport.lowercased() {
        case "webrtc": return "Web /Play"
        case "moonlight", "rtsp": return "Moonlight"
        default: return transport.isEmpty ? "Stream" : transport
        }
    }

    public var bitrateText: String {
        if bitrateKbps >= 1000 {
            let mbps = Double(bitrateKbps) / 1000.0
            return String(format: "%.1f Mbps", mbps)
        }
        return "\(bitrateKbps) kbps"
    }
}

public struct PairedClientInfo: Codable, Equatable, Identifiable {
    public let uuid: String
    public let name: String

    public var id: String { uuid }

    public var displayName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名设备" : name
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

    public init(
        version: String = "",
        hostName: String = Host.current().localizedName ?? "Mac",
        webPort: Int = 47990,
        credentialsConfigured: Bool = true,
        screenCaptureAllowed: Bool = true,
        activeSessions: Int = 0,
        runningAppId: Int = 0,
        sessions: [ActiveSessionInfo] = [],
        pairedClients: [PairedClientInfo] = []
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
}

public struct PermissionSnapshot: Equatable {
    public let screenRecording: Bool
    public let accessibility: Bool
    public let microphoneGranted: Bool

    public var coreReady: Bool {
        screenRecording && accessibility
    }

    public init(screenRecording: Bool, accessibility: Bool, microphoneGranted: Bool) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.microphoneGranted = microphoneGranted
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
