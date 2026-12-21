import Foundation

public enum HostNoticeCategory: String, CaseIterable, Sendable {
    case pairing, streaming, interruption, recovery
}

public enum HostNotice: Equatable, Sendable {
    case pairingRequested
    case paired(String)
    case started(String)
    case ended(String)
    case interrupted(String)
    case recovered

    public var category: HostNoticeCategory {
        switch self {
        case .pairingRequested, .paired: return .pairing
        case .started, .ended: return .streaming
        case .interrupted: return .interruption
        case .recovered: return .recovery
        }
    }
}

/// Only consume successfully polled, ready snapshots. A missed poll or a
/// restarted core must not look like a mass disconnect or a new pairing.
struct HostActivity {
    private var instance: String?
    private var sequence: UInt64 = 0
    private var pending = false
    private var clients = Set<String>()
    private var names = [String: String]()

    mutating func consume(_ status: EngineStatusPayload) -> [HostNotice] {
        let initial = instance != status.instanceId
        var notices = [HostNotice]()
        if initial {
            instance = status.instanceId
            sequence = status.streamEvents.last?.sequence ?? 0
            pending = false
            names.removeAll()
        }
        if status.pairingPending && !pending { notices.append(.pairingRequested) }
        pending = status.pairingPending
        if !initial {
            for device in status.pairedClients where !clients.contains(device.uuid) {
                notices.append(.paired(device.displayName))
            }
        }
        clients = Set(status.pairedClients.map(\.uuid))
        let current = Dictionary(status.sessions.map { ($0.id, $0.clientName) }, uniquingKeysWith: { _, next in next })
        for event in status.streamEvents where event.sequence > sequence {
            sequence = event.sequence
            let name = current[event.sessionId] ?? names[event.sessionId] ?? ""
            switch event.kind {
            case "started": notices.append(.started(name))
            case "timeout", "transport", "protocol": notices.append(.interrupted(name))
            case "ended", "peer", "administrator": notices.append(.ended(name))
            default: break
            }
        }
        names = current
        return notices
    }
}

extension EngineLifecycleState {
    public func menuSymbol(permissionsReady: Bool, pairingPending: Bool) -> String {
        if self == .stopped { return "stop.circle" }
        if !permissionsReady { return "exclamationmark.triangle" }
        switch self {
        case .degraded, .unresponsive, .error: return "exclamationmark.triangle"
        case .starting: return "hourglass"
        case .streaming: return "play.tv.fill"
        case .running: return pairingPending ? "person.badge.plus" : "sparkle"
        case .stopped: return "stop.circle"
        }
    }
}
