import Foundation

public enum MizarDefaults {
    public static let defaultBasePort: Int = 47989
    public static let defaultWebPort: Int = defaultBasePort + 1
}

public enum CoreExitCode {
    public static let cleanShutdown: Int32 = 0
    public static let missingAsset: Int32 = 66
    public static let invalidConfig: Int32 = 78
    public static let restartRequested: Int32 = 85
    public static let instanceConflict: Int32 = 86
    public static let encoderHung: Int32 = 87
}

public enum CoreReadiness: String, Codable, Equatable, Sendable {
    case starting
    case ready
    case degraded
    case stopping
}

public enum EngineLifecycleState: Equatable, Sendable {
    case stopped
    case starting
    case running
    case streaming(Int)
    case degraded(String)
    case unresponsive(String)
    case error(String)

    public var label: String {
        switch self {
        case .stopped: return MizarStrings.text("Stopped")
        case .starting: return MizarStrings.text("Starting")
        case .running: return MizarStrings.text("Running")
        case .streaming(let count): return count > 1 ? MizarStrings.text("Streaming (%@)", "\(count)") : MizarStrings.text("Streaming")
        case .degraded: return MizarStrings.text("Degraded")
        case .unresponsive: return MizarStrings.text("Unresponsive")
        case .error: return MizarStrings.text("Error")
        }
    }

    public var key: String {
        switch self {
        case .stopped: return "stopped"
        case .starting: return "starting"
        case .running: return "running"
        case .streaming: return "streaming"
        case .degraded: return "degraded"
        case .unresponsive: return "unresponsive"
        case .error: return "error"
        }
    }

    public var detailMessage: String? {
        switch self {
        case .degraded(let message), .unresponsive(let message), .error(let message):
            return message
        case .stopped, .starting, .running, .streaming:
            return nil
        }
    }

    /// True while a supervised core process is alive (even if starting, degraded, or unresponsive).
    public var isActive: Bool {
        switch self {
        case .starting, .running, .streaming, .degraded, .unresponsive:
            return true
        case .stopped, .error:
            return false
        }
    }

    /// True only when core IPC, Admin HTTPS, and local auth token are all healthy and ready.
    public var isReady: Bool {
        switch self {
        case .running, .streaming:
            return true
        case .stopped, .starting, .degraded, .unresponsive, .error:
            return false
        }
    }
}

public struct EngineHealthPolicy: Equatable, Sendable {
    public let startupGraceSeconds: TimeInterval
    public let startingPollInterval: TimeInterval
    public let steadyPollInterval: TimeInterval
    public let unresponsiveFailureThreshold: Int
    public let gracefulStopTimeoutSeconds: TimeInterval
    public let keepaliveIntervalSeconds: TimeInterval
    public let keepaliveTimeoutSeconds: TimeInterval
    public let reconnectInitialDelaySeconds: TimeInterval
    public let reconnectMaxDelaySeconds: TimeInterval

    public init(
        startupGraceSeconds: TimeInterval = 8.0,
        startingPollInterval: TimeInterval = 0.5,
        steadyPollInterval: TimeInterval = 1.5,
        unresponsiveFailureThreshold: Int = 3,
        gracefulStopTimeoutSeconds: TimeInterval = 3.0,
        keepaliveIntervalSeconds: TimeInterval = 15.0,
        keepaliveTimeoutSeconds: TimeInterval = 5.0,
        reconnectInitialDelaySeconds: TimeInterval = 0.15,
        reconnectMaxDelaySeconds: TimeInterval = 2.0
    ) {
        self.startupGraceSeconds = max(0, startupGraceSeconds)
        self.startingPollInterval = max(0.05, startingPollInterval)
        self.steadyPollInterval = max(0.05, steadyPollInterval)
        self.unresponsiveFailureThreshold = max(1, unresponsiveFailureThreshold)
        self.gracefulStopTimeoutSeconds = max(0.1, gracefulStopTimeoutSeconds)
        self.keepaliveIntervalSeconds = max(0.1, keepaliveIntervalSeconds)
        self.keepaliveTimeoutSeconds = max(0.1, keepaliveTimeoutSeconds)
        self.reconnectInitialDelaySeconds = max(0.02, reconnectInitialDelaySeconds)
        self.reconnectMaxDelaySeconds = max(self.reconnectInitialDelaySeconds, reconnectMaxDelaySeconds)
    }
}

public struct ActiveSessionInfo: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let clientName: String
    public let appName: String
    public let address: String
    public let transport: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let scale: Double
    public let bitrateKbps: Int

    public var displayName: String {
        if !clientName.isEmpty { return clientName }
        if !appName.isEmpty { return appName }
        if !address.isEmpty { return address }
        return MizarStrings.text("Unknown device")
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
        id: String,
        clientName: String,
        appName: String,
        address: String,
        transport: String,
        width: Int,
        height: Int,
        fps: Int,
        scale: Double,
        bitrateKbps: Int
    ) {
        self.id = id
        self.clientName = clientName
        self.appName = appName
        self.address = address
        self.transport = transport
        self.width = width
        self.height = height
        self.fps = fps
        self.scale = scale
        self.bitrateKbps = bitrateKbps
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case clientName
        case appName
        case address
        case transport
        case width
        case height
        case fps
        case scale
        case bitrateKbps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        guard !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "session id must not be empty")
        }
        let transport = try c.decode(String.self, forKey: .transport)
        guard !transport.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .transport, in: c, debugDescription: "session transport must not be empty")
        }
        let width = try c.decode(Int.self, forKey: .width)
        let height = try c.decode(Int.self, forKey: .height)
        let fps = try c.decode(Int.self, forKey: .fps)
        let scale = try c.decode(Double.self, forKey: .scale)
        let bitrateKbps = try c.decode(Int.self, forKey: .bitrateKbps)
        guard width >= 0, height >= 0, fps >= 0, bitrateKbps >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .width, in: c, debugDescription: "session metrics must be non-negative")
        }

        self.id = id
        self.clientName = try c.decode(String.self, forKey: .clientName)
        self.appName = try c.decode(String.self, forKey: .appName)
        self.address = try c.decode(String.self, forKey: .address)
        self.transport = transport
        self.width = width
        self.height = height
        self.fps = fps
        self.scale = scale
        self.bitrateKbps = bitrateKbps
    }
}

public struct PairedClientInfo: Codable, Equatable, Identifiable, Sendable {
    public let uuid: String
    public let name: String

    public var id: String { uuid }

    public var displayName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? MizarStrings.text("Unnamed device") : name
    }

    public init(uuid: String, name: String) {
        self.uuid = uuid
        self.name = name
    }

    private enum CodingKeys: String, CodingKey {
        case uuid
        case name
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let uuid = try c.decode(String.self, forKey: .uuid)
        guard !uuid.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .uuid, in: c, debugDescription: "paired client uuid must not be empty")
        }
        self.uuid = uuid
        self.name = try c.decode(String.self, forKey: .name)
    }
}

public struct StreamEvent: Codable, Equatable, Sendable {
    public let sequence: UInt64
    public let sessionId: String
    public let kind: String
}

public struct EngineStatusPayload: Codable, Equatable, Sendable {
    public let instanceId: String
    public let pid: Int32
    public let generation: UInt64
    public let version: String
    public let hostName: String
    public let webPort: Int
    public let readiness: CoreReadiness
    public let httpReady: Bool
    public let localAuthTokenReady: Bool
    public let localAuthTokenPath: String
    public let localAuthTokenGeneration: UInt64?
    public let credentialsConfigured: Bool
    public let remoteAccessEnabled: Bool
    public let screenCaptureAllowed: Bool
    public let activeSessions: Int
    public let runningAppId: Int
    public let sessions: [ActiveSessionInfo]
    public let pairedClients: [PairedClientInfo]
    public let pairingPending: Bool
    public let streamEvents: [StreamEvent]

    public init(
        instanceId: String = "test-instance",
        pid: Int32 = 1,
        generation: UInt64 = 1,
        version: String = "",
        hostName: String = Host.current().localizedName ?? "Mac",
        webPort: Int = MizarDefaults.defaultWebPort,
        readiness: CoreReadiness = .ready,
        httpReady: Bool = true,
        localAuthTokenReady: Bool = true,
        localAuthTokenPath: String = "",
        localAuthTokenGeneration: UInt64? = nil,
        credentialsConfigured: Bool = true,
        remoteAccessEnabled: Bool = false,
        screenCaptureAllowed: Bool = true,
        activeSessions: Int = 0,
        runningAppId: Int = 0,
        sessions: [ActiveSessionInfo] = [],
        pairedClients: [PairedClientInfo] = [],
        pairingPending: Bool = false,
        streamEvents: [StreamEvent] = []
    ) {
        self.instanceId = instanceId
        self.pid = pid
        self.generation = generation
        self.version = version
        self.hostName = hostName
        self.webPort = webPort
        self.readiness = readiness
        self.httpReady = httpReady
        self.localAuthTokenReady = localAuthTokenReady
        self.localAuthTokenPath = localAuthTokenPath
        self.localAuthTokenGeneration = localAuthTokenGeneration
        self.credentialsConfigured = credentialsConfigured
        self.remoteAccessEnabled = remoteAccessEnabled
        self.screenCaptureAllowed = screenCaptureAllowed
        self.activeSessions = activeSessions
        self.runningAppId = runningAppId
        self.sessions = sessions
        self.pairedClients = pairedClients
        self.pairingPending = pairingPending
        self.streamEvents = streamEvents
    }

    public func replacingTelemetry(activeSessions: Int, sessions: [ActiveSessionInfo]) -> EngineStatusPayload {
        EngineStatusPayload(
            instanceId: instanceId,
            pid: pid,
            generation: generation,
            version: version,
            hostName: hostName,
            webPort: webPort,
            readiness: readiness,
            httpReady: httpReady,
            localAuthTokenReady: localAuthTokenReady,
            localAuthTokenPath: localAuthTokenPath,
            localAuthTokenGeneration: localAuthTokenGeneration,
            credentialsConfigured: credentialsConfigured,
            remoteAccessEnabled: remoteAccessEnabled,
            screenCaptureAllowed: screenCaptureAllowed,
            activeSessions: activeSessions,
            runningAppId: runningAppId,
            sessions: sessions,
            pairedClients: pairedClients,
            pairingPending: pairingPending,
            streamEvents: streamEvents
        )
    }

    private enum CodingKeys: String, CodingKey {
        case instanceId
        case pid
        case generation
        case version
        case hostName
        case webPort
        case readiness
        case httpReady
        case localAuthTokenReady
        case localAuthTokenPath
        case localAuthTokenGeneration
        case credentialsConfigured
        case remoteAccessEnabled
        case screenCaptureAllowed
        case activeSessions
        case runningAppId
        case sessions
        case pairedClients
        case pairingPending
        case streamEvents
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        let instanceId = try c.decode(String.self, forKey: .instanceId)
        guard !instanceId.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .instanceId, in: c, debugDescription: "instanceId must not be empty")
        }

        let pid = try c.decode(Int32.self, forKey: .pid)
        guard pid > 0 else {
            throw DecodingError.dataCorruptedError(forKey: .pid, in: c, debugDescription: "pid must be > 0")
        }

        let webPort = try c.decode(Int.self, forKey: .webPort)
        guard (1...65535).contains(webPort) else {
            throw DecodingError.dataCorruptedError(forKey: .webPort, in: c, debugDescription: "webPort must be in 1...65535")
        }

        let activeSessions = try c.decode(Int.self, forKey: .activeSessions)
        guard activeSessions >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .activeSessions, in: c, debugDescription: "activeSessions must be >= 0")
        }

        self.instanceId = instanceId
        self.pid = pid
        self.generation = try c.decode(UInt64.self, forKey: .generation)
        self.version = try c.decode(String.self, forKey: .version)
        self.hostName = try c.decode(String.self, forKey: .hostName)
        self.webPort = webPort
        self.readiness = try c.decode(CoreReadiness.self, forKey: .readiness)
        self.httpReady = try c.decode(Bool.self, forKey: .httpReady)
        self.localAuthTokenReady = try c.decode(Bool.self, forKey: .localAuthTokenReady)
        self.localAuthTokenPath = try c.decode(String.self, forKey: .localAuthTokenPath)
        self.localAuthTokenGeneration = try c.decodeIfPresent(UInt64.self, forKey: .localAuthTokenGeneration)
        self.credentialsConfigured = try c.decode(Bool.self, forKey: .credentialsConfigured)
        self.remoteAccessEnabled = try c.decode(Bool.self, forKey: .remoteAccessEnabled)
        self.screenCaptureAllowed = try c.decode(Bool.self, forKey: .screenCaptureAllowed)
        self.activeSessions = activeSessions
        self.runningAppId = try c.decode(Int.self, forKey: .runningAppId)
        self.sessions = try c.decode([ActiveSessionInfo].self, forKey: .sessions)
        self.pairedClients = try c.decode([PairedClientInfo].self, forKey: .pairedClients)
        self.pairingPending = try c.decodeIfPresent(Bool.self, forKey: .pairingPending) ?? false
        self.streamEvents = try c.decodeIfPresent([StreamEvent].self, forKey: .streamEvents) ?? []
    }
}

public struct ControlErrorPayload: Codable, Equatable, Sendable {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    private enum CodingKeys: String, CodingKey {
        case code
        case message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let code = try c.decode(String.self, forKey: .code)
        let message = try c.decode(String.self, forKey: .message)
        guard !code.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .code, in: c, debugDescription: "error.code must not be empty")
        }
        guard !message.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .message, in: c, debugDescription: "error.message must not be empty")
        }
        self.code = code
        self.message = message
    }
}

public struct ControlResponse<T: Decodable>: Decodable {
    public let ok: Bool
    public let data: T?
    public let error: ControlErrorPayload?
}

public struct DisconnectResult: Codable, Equatable, Sendable {
    public let disconnected: Int

    public init(disconnected: Int) {
        self.disconnected = disconnected
    }
}

public struct PinResult: Codable, Equatable, Sendable {
    public let paired: Bool

    public init(paired: Bool) {
        self.paired = paired
    }
}

public struct UnpairResult: Codable, Equatable, Sendable {
    public let unpaired: Bool

    public init(unpaired: Bool) {
        self.unpaired = unpaired
    }
}

public struct CredentialsSetupResult: Codable, Equatable, Sendable {
    public let credentialsConfigured: Bool

    public init(credentialsConfigured: Bool) {
        self.credentialsConfigured = credentialsConfigured
    }
}

public struct RestartResult: Codable, Equatable, Sendable {
    public let restarting: Bool
    public let instanceId: String
    public let pid: Int32
    public let generation: UInt64

    public init(restarting: Bool, instanceId: String, pid: Int32, generation: UInt64) {
        self.restarting = restarting
        self.instanceId = instanceId
        self.pid = pid
        self.generation = generation
    }
}

public struct ShutdownResult: Codable, Equatable, Sendable {
    public let shuttingDown: Bool
    public let instanceId: String
    public let pid: Int32
    public let generation: UInt64

    public init(shuttingDown: Bool, instanceId: String, pid: Int32, generation: UInt64) {
        self.shuttingDown = shuttingDown
        self.instanceId = instanceId
        self.pid = pid
        self.generation = generation
    }
}

public struct SubscribeResult: Codable, Equatable, Sendable {
    public let subscribed: Bool
    public let telemetry: Bool
    public let protocolVersion: Int
    public let stateSeq: UInt64

    public init(subscribed: Bool, telemetry: Bool, protocolVersion: Int, stateSeq: UInt64) {
        self.subscribed = subscribed
        self.telemetry = telemetry
        self.protocolVersion = protocolVersion
        self.stateSeq = stateSeq
    }

    private enum CodingKeys: String, CodingKey {
        case subscribed
        case telemetry
        case protocolVersion
        case stateSeq = "state_seq"
    }
}

public struct SetTelemetryResult: Codable, Equatable, Sendable {
    public let telemetry: Bool

    public init(telemetry: Bool) {
        self.telemetry = telemetry
    }
}

public struct PongResult: Codable, Equatable, Sendable {
    public let pong: Bool
    public let stateSeq: UInt64

    public init(pong: Bool, stateSeq: UInt64) {
        self.pong = pong
        self.stateSeq = stateSeq
    }

    private enum CodingKeys: String, CodingKey {
        case pong
        case stateSeq = "state_seq"
    }
}

public struct UnsubscribeResult: Codable, Equatable, Sendable {
    public let subscribed: Bool

    public init(subscribed: Bool) {
        self.subscribed = subscribed
    }
}

public struct ControlTelemetryPayload: Codable, Equatable, Sendable {
    public let activeSessions: Int
    public let sessions: [ActiveSessionInfo]

    public init(activeSessions: Int, sessions: [ActiveSessionInfo]) {
        self.activeSessions = activeSessions
        self.sessions = sessions
    }

    private enum CodingKeys: String, CodingKey {
        case activeSessions
        case sessions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let activeSessions = try c.decode(Int.self, forKey: .activeSessions)
        guard activeSessions >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .activeSessions, in: c, debugDescription: "activeSessions must be >= 0")
        }
        self.activeSessions = activeSessions
        self.sessions = try c.decode([ActiveSessionInfo].self, forKey: .sessions)
    }
}

public struct PermissionRevokedPayload: Codable, Equatable, Sendable {
    public let permission: String
    public let reason: String

    public init(permission: String, reason: String) {
        self.permission = permission
        self.reason = reason
    }
}

public enum TelemetryVisibilitySource: Hashable, Sendable {
    case popover
    case consoleWindow
}

public enum NetworkEndpointKind: String, Equatable, CaseIterable, Sendable {
    case lan, tailscale

    public var label: String { self == .lan ? MizarStrings.text("LAN") : "Tailscale / VPN" }

    public var key: String { rawValue }

    public var priority: Int {
        switch self {
        case .lan: return 0
        case .tailscale: return 1
        }
    }
}

public struct NetworkEndpoint: Equatable, Identifiable, Sendable {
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
            "kindLabel": kind.label,
            "adminUrl": adminURL(port: port),
            "playUrl": playURL(port: port),
            "isPrimary": isPrimary
        ]
    }
}

public struct PermissionSnapshot: Equatable, Sendable {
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

public struct RestartBackoffPolicy: Equatable, Sendable {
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
