import Foundation
import Network

// MARK: - Network Endpoint Monitoring (NWPathMonitor + Debounce)

public protocol NetworkEndpointMonitoring: AnyObject {
    func start(onChange: @escaping @MainActor ([NetworkEndpoint]) -> Void)
    func stop()
    func currentEndpoints() -> [NetworkEndpoint]
}

/// Zero-polling network endpoint monitor backed by `NWPathMonitor`.
/// Coalesces rapid interface/route transitions via a short debounce window (~300ms)
/// and emits updates on `@MainActor` only when the discovered endpoint list actually changes.
public final class NWNetworkEndpointMonitor: NetworkEndpointMonitoring, @unchecked Sendable {
    private let queue: DispatchQueue
    private let debounceInterval: TimeInterval
    private let discoverer: @Sendable () -> [NetworkEndpoint]

    private let lock = NSLock()
    private var monitor: NWPathMonitor?
    private var debounceWorkItem: DispatchWorkItem?
    private var lastEndpoints: [NetworkEndpoint]?
    private var onChange: (@MainActor ([NetworkEndpoint]) -> Void)?

    public init(
        debounceInterval: TimeInterval = 0.3,
        discoverer: @escaping @Sendable () -> [NetworkEndpoint] = { NetworkDiscovery.discoverEndpoints() }
    ) {
        self.queue = DispatchQueue(label: "io.github.trimbit.mizar.network-monitor", qos: .utility)
        self.debounceInterval = max(0.01, debounceInterval)
        self.discoverer = discoverer
    }

    public func currentEndpoints() -> [NetworkEndpoint] {
        let eps = discoverer()
        lock.lock()
        lastEndpoints = eps
        lock.unlock()
        return eps
    }

    public func start(onChange: @escaping @MainActor ([NetworkEndpoint]) -> Void) {
        lock.lock()
        self.onChange = onChange
        if monitor != nil {
            lock.unlock()
            return
        }
        let pathMonitor = NWPathMonitor()
        self.monitor = pathMonitor
        lock.unlock()

        pathMonitor.pathUpdateHandler = { [weak self] _ in
            self?.scheduleRefresh()
        }
        pathMonitor.start(queue: queue)
    }

    public func stop() {
        lock.lock()
        let pathMonitor = monitor
        monitor = nil
        let work = debounceWorkItem
        debounceWorkItem = nil
        onChange = nil
        lock.unlock()

        work?.cancel()
        pathMonitor?.cancel()
    }

    /// Triggers a debounced endpoint discovery (exposed internally for unit tests).
    func triggerPathChangeForTesting() {
        queue.async { [weak self] in
            self?.scheduleRefresh()
        }
    }

    private func scheduleRefresh() {
        lock.lock()
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.performDiscoveryAndNotify()
        }
        debounceWorkItem = item
        let delay = debounceInterval
        lock.unlock()

        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func performDiscoveryAndNotify() {
        let discovered = discoverer()
        lock.lock()
        let changed = (lastEndpoints != discovered)
        if changed {
            lastEndpoints = discovered
        }
        let handler = onChange
        lock.unlock()

        guard changed, let handler else { return }
        Task { @MainActor in
            handler(discovered)
        }
    }

    deinit {
        stop()
    }
}

// MARK: - Login Item Monitoring (Event-Driven SMAppService)

public protocol LoginItemMonitoring: AnyObject {
    var isEnabled: Bool { get }
    var statusKey: String { get }
    var statusDescription: String { get }
    func setEnabled(_ enabled: Bool) throws
    func bridgeDictionary() -> [String: Any]
}

public final class SystemLoginItemMonitor: LoginItemMonitoring {
    public init() {}

    public var isEnabled: Bool { LoginItemManager.isEnabled }
    public var statusKey: String { LoginItemManager.statusKey }
    public var statusDescription: String { LoginItemManager.statusDescription }

    public func setEnabled(_ enabled: Bool) throws {
        try LoginItemManager.setEnabled(enabled)
    }

    public func bridgeDictionary() -> [String: Any] {
        LoginItemManager.bridgeDictionary()
    }
}

// MARK: - TCC Permission Monitoring (Zero Polling Once Core Ready)

public protocol PermissionSnapshotProviding: AnyObject {
    func currentSnapshot() -> PermissionSnapshot
}

public final class SystemPermissionProvider: PermissionSnapshotProviding {
    public init() {}

    public func currentSnapshot() -> PermissionSnapshot {
        PermissionManager.currentSnapshot()
    }
}

/// Manages macOS TCC permission checks with zero idle overhead.
///
/// Rules:
/// - Checks on launch, app activation (`didBecomeActive`), explicit user/RPC request, or core `permissionRevoked` event.
/// - Once `snapshot.coreReady == true`, ZERO periodic polling ever runs.
/// - Only runs a gentle backoff timer while `!snapshot.coreReady && isPermissionUIOpen`,
///   cancelling immediately as soon as permissions become ready or the permission UI closes.
@MainActor
public final class PermissionMonitor {
    public nonisolated static let defaultBackoffIntervals: [TimeInterval] = [1.0, 2.0, 3.0, 5.0]

    private let provider: PermissionSnapshotProviding
    private let backoffIntervals: [TimeInterval]
    private var retryIndex: Int = 0
    private var backoffWorkItem: DispatchWorkItem?

    public private(set) var snapshot: PermissionSnapshot
    public private(set) var isPermissionUIOpen: Bool = false
    public var onChange: ((PermissionSnapshot) -> Void)?

    public var isPollingActive: Bool {
        backoffWorkItem != nil
    }

    public init(
        provider: PermissionSnapshotProviding = SystemPermissionProvider(),
        initialSnapshot: PermissionSnapshot? = nil,
        backoffIntervals: [TimeInterval] = PermissionMonitor.defaultBackoffIntervals
    ) {
        self.provider = provider
        self.backoffIntervals = backoffIntervals.isEmpty ? Self.defaultBackoffIntervals : backoffIntervals
        self.snapshot = initialSnapshot ?? PermissionSnapshot(
            screenRecording: true,
            accessibility: true,
            systemAudio: true,
            microphoneGranted: false
        )
    }

    @discardableResult
    public func refreshNow() -> PermissionSnapshot {
        let next = provider.currentSnapshot()
        applySnapshot(next)
        return next
    }

    public func setPermissionUIOpen(_ open: Bool) {
        guard isPermissionUIOpen != open else { return }
        isPermissionUIOpen = open
        if open {
            retryIndex = 0
            _ = refreshNow()
            scheduleBackoffIfNeeded()
        } else {
            stopBackoff()
        }
    }

    public func handleApplicationDidBecomeActive() {
        _ = refreshNow()
    }

    /// Reacts to a `permissionRevoked` event pushed from `mizar-core`.
    /// Immediately re-probes TCC and, if core explicitly reports a revoked permission
    /// while the local cached snapshot still says granted, marks screenRecording as false
    /// so UI surfaces the revocation without waiting for an app restart.
    public func handlePermissionRevoked(kind: String? = nil) {
        var next = provider.currentSnapshot()
        if let kind = kind?.lowercased() {
            switch kind {
            case "screen_recording", "screenrecording", "screen_capture", "screencapture":
                if next.screenRecording {
                    next = PermissionSnapshot(
                        screenRecording: false,
                        accessibility: next.accessibility,
                        systemAudio: false,
                        microphoneGranted: next.microphoneGranted
                    )
                }
            case "accessibility":
                if next.accessibility {
                    next = PermissionSnapshot(
                        screenRecording: next.screenRecording,
                        accessibility: false,
                        systemAudio: next.systemAudio,
                        microphoneGranted: next.microphoneGranted
                    )
                }
            default:
                break
            }
        }
        applySnapshot(next)
    }

    public func stop() {
        stopBackoff()
        onChange = nil
    }

    private func applySnapshot(_ next: PermissionSnapshot) {
        let changed = (next != snapshot)
        if changed {
            snapshot = next
            onChange?(next)
        }
        if next.coreReady {
            stopBackoff()
        } else if isPermissionUIOpen && backoffWorkItem == nil {
            scheduleBackoffIfNeeded()
        }
    }

    private func scheduleBackoffIfNeeded() {
        guard !snapshot.coreReady, isPermissionUIOpen else {
            stopBackoff()
            return
        }
        stopBackoff()
        let delay = backoffIntervals[min(retryIndex, backoffIntervals.count - 1)]
        retryIndex = min(retryIndex + 1, backoffIntervals.count - 1)

        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.backoffWorkItem = nil
                guard self.isPermissionUIOpen, !self.snapshot.coreReady else { return }
                _ = self.refreshNow()
                if !self.snapshot.coreReady && self.isPermissionUIOpen {
                    self.scheduleBackoffIfNeeded()
                }
            }
        }
        backoffWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func stopBackoff() {
        backoffWorkItem?.cancel()
        backoffWorkItem = nil
        retryIndex = 0
    }
}
