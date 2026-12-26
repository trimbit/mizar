import Combine
import Foundation

/// Minimal, equatable snapshot of what the macOS menu bar `NSStatusItem` needs to render.
/// Kept completely isolated from high-frequency telemetry, session metrics, logs, and endpoints
/// so unrelated `EngineController` changes never invalidate or repaint the menu bar icon.
public struct MenuBarPresenceState: Equatable, Sendable {
    public let symbolName: String
    public let isStreaming: Bool
    public let hasAlert: Bool
    public let pairingPending: Bool
    public let accessibilityLabel: String
    public let tooltip: String

    public init(
        symbolName: String,
        isStreaming: Bool,
        hasAlert: Bool,
        pairingPending: Bool,
        accessibilityLabel: String,
        tooltip: String
    ) {
        self.symbolName = symbolName
        self.isStreaming = isStreaming
        self.hasAlert = hasAlert
        self.pairingPending = pairingPending
        self.accessibilityLabel = accessibilityLabel
        self.tooltip = tooltip
    }

    public static func derive(
        lifecycle: EngineLifecycleState,
        permissionsReady: Bool,
        pairingPending: Bool
    ) -> MenuBarPresenceState {
        let effectivePairing = lifecycle.isActive && pairingPending
        let symbol = lifecycle.menuSymbol(
            permissionsReady: permissionsReady,
            pairingPending: effectivePairing
        )
        let isStreaming: Bool = {
            if case .streaming = lifecycle { return true }
            return false
        }()
        let hasAlert: Bool = {
            if lifecycle == .stopped { return false }
            if !permissionsReady { return true }
            switch lifecycle {
            case .degraded, .unresponsive, .error:
                return true
            case .stopped, .starting, .running, .streaming:
                return false
            }
        }()
        return MenuBarPresenceState(
            symbolName: symbol,
            isStreaming: isStreaming,
            hasAlert: hasAlert,
            pairingPending: effectivePairing,
            accessibilityLabel: "Mizar · \(lifecycle.label)",
            tooltip: effectivePairing ? MizarStrings.text("Pairing requested") : lifecycle.label
        )
    }
}

/// Dedicated observable slice for the menu bar status item.
/// Only emits `objectWillChange` when `MenuBarPresenceState` actually changes.
@MainActor
public final class MenuBarPresence: ObservableObject {
    @Published public private(set) var state: MenuBarPresenceState

    public init(state: MenuBarPresenceState) {
        self.state = state
    }

    public convenience init(
        lifecycle: EngineLifecycleState = .stopped,
        permissionsReady: Bool = true,
        pairingPending: Bool = false
    ) {
        self.init(state: .derive(
            lifecycle: lifecycle,
            permissionsReady: permissionsReady,
            pairingPending: pairingPending
        ))
    }

    public func update(_ next: MenuBarPresenceState) {
        guard next != state else { return }
        state = next
    }
}
