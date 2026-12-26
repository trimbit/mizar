import AppKit
import Combine
import Darwin
import Foundation

@MainActor
public final class EngineController: ObservableObject {
    private enum LifecycleIntent {
        case idle
        case running
        case stopping
        case restarting
    }

    @Published public private(set) var lifecycle: EngineLifecycleState = .stopped
    @Published public private(set) var status: EngineStatusPayload?
    @Published public private(set) var permissions: PermissionSnapshot
    @Published public private(set) var endpoints: [NetworkEndpoint]
    @Published public private(set) var recentLogs: [String] = []
    @Published public private(set) var lastError: String?
    @Published public private(set) var lastPollError: String?
    @Published public private(set) var consecutivePollFailures: Int = 0
    @Published public private(set) var tokenReady: Bool = false
    @Published public private(set) var tokenLoadError: String?
    @Published public private(set) var tokenGeneration: Int = 0
    @Published public private(set) var currentGeneration: UInt64 = 0
    @Published public private(set) var currentInstanceId: String?
    @Published public private(set) var currentPid: Int32?
    @Published public private(set) var crashBackoffAttempts: Int = 0
    @Published public var loginItemEnabled: Bool

    /// Dedicated fine-grained slice for the menu bar status item.
    /// High-frequency telemetry, logs, and unrelated mutations never emit `menuBarPresence.objectWillChange`.
    public let menuBarPresence: MenuBarPresence

    /// Kept in memory only; never logged, never persisted to UserDefaults/cookies/localStorage.
    public private(set) var currentLocalAuthToken: String?
    private var lastLoadedTokenPath: String?
    private var lastLoadedTokenGeneration: UInt64?
    private var lastPublishedToken: String?

    public let hostEvents = PassthroughSubject<MizarHostEvent, Never>()
    public var onHostNotice: ((HostNotice) -> Void)?
    private var activity = HostActivity()
    private var awaitingRecovery = false

    /// Tracks which UI surfaces are currently visible and require live telemetry updates.
    public private(set) var activeTelemetrySources: Set<TelemetryVisibilitySource> = []
    public var isTelemetrySubscribed: Bool { !activeTelemetrySources.isEmpty }

    private var process: ManagedCoreProcess?
    private var eventStream: ControlEventStreaming?
    private var inFlightOneShotGeneration: UInt64?
    private var lastStateSeq: UInt64 = 0
    private var lastPermissionRevokedSeq: UInt64 = 0
    private var lifecycleIntent: LifecycleIntent = .idle
    private var lastLaunchDate: Date?
    private var hasEverBecomeReady = false
    /// Set while a new core may still be starting up. Running out ends the grace period and checks once more.
    private var startupGraceWorkItem: DispatchWorkItem?
    private var isShuttingDown = false
    private var delayedRestartWorkItem: DispatchWorkItem?
    private var generationLogs: [String] = []
    private let backoffPolicy: RestartBackoffPolicy
    private let healthPolicy: EngineHealthPolicy
    private let maxLogLines = 300

    public let controlSocketPath: String
    private let lockFilePath: String?
    private let client: ControlTransport
    private let eventStreamFactory: ControlEventStreamFactory?
    private let processLauncher: CoreProcessLauncher
    private let coreBinaryResolver: () -> URL?
    private let tokenLoader: (String) throws -> String

    private let shouldRefreshLocalEnvironment: Bool
    private let networkMonitor: NetworkEndpointMonitoring?
    private let permissionMonitor: PermissionMonitor?
    private let loginItemMonitor: LoginItemMonitoring?
    private let notificationCenter: NotificationCenter
    private var appActivationObserver: NSObjectProtocol?

    public init(
        controlSocketPath: String? = nil,
        lockFilePath: String? = nil,
        transport: ControlTransport? = nil,
        eventStreamFactory: ControlEventStreamFactory? = nil,
        processLauncher: CoreProcessLauncher? = nil,
        coreBinaryResolver: (() -> URL?)? = nil,
        tokenLoader: ((String) throws -> String)? = nil,
        backoffPolicy: RestartBackoffPolicy = RestartBackoffPolicy(),
        healthPolicy: EngineHealthPolicy = EngineHealthPolicy(),
        refreshEnvironment: Bool = true,
        networkMonitor: NetworkEndpointMonitoring? = nil,
        permissionProvider: PermissionSnapshotProviding? = nil,
        permissionBackoffIntervals: [TimeInterval] = PermissionMonitor.defaultBackoffIntervals,
        loginItemMonitor: LoginItemMonitoring? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        let sockPath = controlSocketPath ?? EngineController.defaultControlSocketPath()
        self.controlSocketPath = sockPath
        self.lockFilePath = lockFilePath
        self.client = transport ?? ControlSocketClient(socketPath: sockPath)
        if let customFactory = eventStreamFactory {
            self.eventStreamFactory = customFactory
        } else if transport == nil {
            self.eventStreamFactory = { path, policy in
                UnixControlEventStream(socketPath: path, policy: policy)
            }
        } else {
            // Custom mock ControlTransport without stream factory (legacy unit tests).
            self.eventStreamFactory = nil
        }
        self.processLauncher = processLauncher ?? CoreProcessSupervisor.launch
        self.coreBinaryResolver = coreBinaryResolver ?? EngineController.resolveCoreBinaryURL
        self.tokenLoader = tokenLoader ?? { path in
            try LocalAuthTokenLoader.loadToken(from: path)
        }
        self.backoffPolicy = backoffPolicy
        self.healthPolicy = healthPolicy
        self.shouldRefreshLocalEnvironment = refreshEnvironment
        self.notificationCenter = notificationCenter

        let resolvedNetworkMonitor: NetworkEndpointMonitoring? = networkMonitor
            ?? (refreshEnvironment ? NWNetworkEndpointMonitor() : nil)
        let resolvedPermissionProvider: PermissionSnapshotProviding? = permissionProvider
            ?? (refreshEnvironment ? SystemPermissionProvider() : nil)
        let resolvedLoginMonitor: LoginItemMonitoring? = loginItemMonitor
            ?? (refreshEnvironment ? SystemLoginItemMonitor() : nil)

        self.networkMonitor = resolvedNetworkMonitor
        self.loginItemMonitor = resolvedLoginMonitor

        let initialPermissions: PermissionSnapshot
        if let permProvider = resolvedPermissionProvider {
            let snap = permProvider.currentSnapshot()
            initialPermissions = snap
            self.permissionMonitor = PermissionMonitor(
                provider: permProvider,
                initialSnapshot: snap,
                backoffIntervals: permissionBackoffIntervals
            )
        } else {
            initialPermissions = PermissionSnapshot(
                screenRecording: true,
                accessibility: true,
                systemAudio: true,
                microphoneGranted: false
            )
            self.permissionMonitor = nil
        }

        let initialEndpoints = resolvedNetworkMonitor?.currentEndpoints() ?? []
        let initialLoginEnabled = resolvedLoginMonitor?.isEnabled ?? false

        self.permissions = initialPermissions
        self.endpoints = initialEndpoints
        self.loginItemEnabled = initialLoginEnabled
        self.menuBarPresence = MenuBarPresence(
            lifecycle: .stopped,
            permissionsReady: initialPermissions.coreReady,
            pairingPending: false
        )

        self.permissionMonitor?.onChange = { [weak self] snapshot in
            self?.applyPermissions(snapshot)
        }

        resolvedNetworkMonitor?.start { [weak self] newEndpoints in
            self?.applyEndpoints(newEndpoints)
        }

        if refreshEnvironment || permissionProvider != nil || loginItemMonitor != nil {
            self.appActivationObserver = notificationCenter.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleApplicationDidBecomeActive()
                }
            }
        }
    }

    deinit {
        eventStream?.stop()
        networkMonitor?.stop()
        if let observer = appActivationObserver {
            notificationCenter.removeObserver(observer)
        }
    }

    public static func defaultControlSocketPath() -> String {
        let dir = "/tmp/mizar-\(getuid())"
        return "\(dir)/control.sock"
    }

    public static var shellVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.0"
    }

    public static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "io.github.trimbit.mizar"
    }

    public static func resolveCoreBinaryURL() -> URL? {
        let fm = FileManager.default

        if let envPath = ProcessInfo.processInfo.environment["MIZAR_CORE_PATH"],
           !envPath.isEmpty,
           fm.isExecutableFile(atPath: envPath) {
            return URL(fileURLWithPath: envPath)
        }

        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let url = execDir.appendingPathComponent("mizar-core")
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }

        // Development fallback when launched via `swift run` inside macos/MizarApp
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        for rel in ["build/mizar-core", "../../build/mizar-core"] {
            let url = cwd.appendingPathComponent(rel).standardizedFileURL
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    public var primaryEndpoint: NetworkEndpoint? {
        endpoints.first
    }

    public var webPort: Int {
        status?.webPort ?? MizarDefaults.defaultWebPort
    }

    public var hostDisplayName: String {
        if let name = status?.hostName, !name.isEmpty {
            return name
        }
        return Host.current().localizedName ?? "Mac"
    }

    public var canShareRemoteLinks: Bool {
        lifecycle.isActive && status?.remoteAccessEnabled == true && !endpoints.isEmpty
    }

    public var primaryPlayURL: String {
        if let ep = primaryEndpoint {
            return ep.playURL(port: webPort)
        }
        return "https://127.0.0.1:\(webPort)/play"
    }

    public var consoleAdminURL: URL {
        URL(string: "https://127.0.0.1:\(webPort)/")!
    }

    public var localhostAdminURL: URL {
        consoleAdminURL
    }

    public var needsNativePermissionOnboarding: Bool {
        !permissions.coreReady
    }

    public var needsOnboarding: Bool {
        if !permissions.coreReady {
            return true
        }
        if let s = status, !s.credentialsConfigured {
            return true
        }
        return false
    }

    public var loginItemStatusKey: String {
        loginItemMonitor?.statusKey ?? LoginItemManager.statusKey
    }

    public var isPermissionPollingActive: Bool {
        permissionMonitor?.isPollingActive ?? false
    }

    // MARK: - UI Visibility & Event-Driven Environment Controls

    /// Drives on-demand `telemetry` subscription on the persistent control stream.
    /// Telemetry is enabled ONLY while at least one UI surface (popover or console window) is visible.
    public func setUIVisible(_ visible: Bool, source: TelemetryVisibilitySource) {
        let wasSubscribed = isTelemetrySubscribed
        if visible {
            activeTelemetrySources.insert(source)
        } else {
            activeTelemetrySources.remove(source)
        }
        let nowSubscribed = isTelemetrySubscribed
        if wasSubscribed != nowSubscribed {
            eventStream?.setTelemetry(nowSubscribed)
        }
    }

    /// Controls conditional TCC permission backoff polling (ONLY active while `!permissions.coreReady && open`).
    public func setPermissionUIVisible(_ visible: Bool) {
        permissionMonitor?.setPermissionUIOpen(visible)
    }

    public func handleApplicationDidBecomeActive() {
        permissionMonitor?.handleApplicationDidBecomeActive()
        refreshLoginItemNow()
    }

    public func refreshPermissionsNow() {
        _ = permissionMonitor?.refreshNow()
    }

    public func refreshLoginItemNow() {
        guard let monitor = loginItemMonitor else { return }
        let nextEnabled = monitor.isEnabled
        if setIfChanged(\.loginItemEnabled, nextEnabled) {
            emitEvent("loginItemChanged", data: monitor.bridgeDictionary())
        }
    }

    public func refreshEndpointsNow() {
        guard let monitor = networkMonitor else { return }
        applyEndpoints(monitor.currentEndpoints())
    }

    /// Explicit one-shot refresh of local environment (never called on a periodic timer).
    public func refreshLocalEnvironment() {
        guard shouldRefreshLocalEnvironment || permissionMonitor != nil || networkMonitor != nil || loginItemMonitor != nil else {
            return
        }
        refreshPermissionsNow()
        refreshEndpointsNow()
        refreshLoginItemNow()
    }

    // MARK: - Lifecycle Controls

    public func start() {
        start(automaticRecovery: false)
    }

    private func start(automaticRecovery: Bool) {
        guard process == nil, !isShuttingDown else { return }
        awaitingRecovery = automaticRecovery

        cancelPendingRestartTask()

        guard let coreURL = coreBinaryResolver() else {
            let msg = MizarStrings.text("Core executable missing (mizar-core)")
            setIfChanged(\.lastError, msg)
            setLifecycle(.error(msg))
            appendLog("[Mizar] ERROR: \(msg)")
            return
        }

        if let conflictMsg = CoreProcessSupervisor.preflight(client: client, controlSocketPath: controlSocketPath, lockFilePath: lockFilePath) {
            setIfChanged(\.lastError, conflictMsg)
            setLifecycle(.error(conflictMsg))
            appendLog("[Mizar] ERROR: \(conflictMsg)")
            return
        }

        ensureControlDirectory()

        let gen = currentGeneration + 1
        setIfChanged(\.currentGeneration, gen)
        let instanceId = "mizar-g\(gen)-\(UUID().uuidString.prefix(8).lowercased())"

        lifecycleIntent = .running
        setIfChanged(\.currentInstanceId, instanceId)
        setIfChanged(\.currentPid, nil)
        setIfChanged(\.status, nil)
        hasEverBecomeReady = false
        lastStateSeq = 0
        lastPermissionRevokedSeq = 0
        setIfChanged(\.consecutivePollFailures, 0)
        setIfChanged(\.lastPollError, nil)
        setIfChanged(\.lastError, nil)
        setIfChanged(\.tokenLoadError, nil)
        generationLogs.removeAll(keepingCapacity: true)
        clearLocalToken(emitIfChanged: false)
        setLifecycle(.starting)
        lastLaunchDate = Date()

        var env = ProcessInfo.processInfo.environment
        env["MIZAR_HOST_MANAGED"] = "1"
        env["MIZAR_CONTROL_SOCKET"] = controlSocketPath
        env["MIZAR_HOST_PID"] = String(getpid())
        env["MIZAR_CORE_GENERATION"] = String(gen)
        env["MIZAR_INSTANCE_ID"] = instanceId
        if let explicitTokenFile = env["MIZAR_LOCAL_TOKEN_FILE"], explicitTokenFile.isEmpty {
            env.removeValue(forKey: "MIZAR_LOCAL_TOKEN_FILE")
        }

        let request = CoreLaunchRequest(
            executableURL: coreURL,
            environment: env,
            generation: gen,
            instanceId: instanceId
        )

        do {
            let proc = try processLauncher(
                request,
                { [weak self] chunk in
                    Task { @MainActor [weak self] in
                        self?.ingestLogChunk(chunk, generation: gen)
                    }
                },
                { [weak self] exitCode, reason in
                    Task { @MainActor [weak self] in
                        self?.handleProcessTermination(
                            generation: gen,
                            exitCode: exitCode,
                            reason: reason
                        )
                    }
                }
            )
            self.process = proc
            setIfChanged(\.currentPid, proc.processIdentifier)
            appendLog("[Mizar] Started mizar-core gen=\(gen) id=\(instanceId) (PID \(proc.processIdentifier)) from \(coreURL.path)")
            startEventStream(generation: gen)
            armStartupGrace()
        } catch {
            lifecycleIntent = .idle
            setIfChanged(\.currentInstanceId, nil)
            setIfChanged(\.currentPid, nil)
            let msg = MizarStrings.text("Couldn’t start Mizar Core (%@)", "\(error.localizedDescription)")
            setIfChanged(\.lastError, msg)
            setLifecycle(.error(msg))
            appendLog("[Mizar] ERROR: \(msg)")
        }
    }

    public func stop() {
        cancelPendingRestartTask()
        lifecycleIntent = .stopping
        stopEventStream()
        clearLocalToken(emitIfChanged: true)

        guard let proc = process else {
            lifecycleIntent = .idle
            setIfChanged(\.status, nil)
            setIfChanged(\.currentPid, nil)
            setIfChanged(\.currentInstanceId, nil)
            setIfChanged(\.lastError, nil)
            setIfChanged(\.lastPollError, nil)
            setIfChanged(\.consecutivePollFailures, 0)
            setLifecycle(.stopped)
            return
        }

        requestGracefulTermination(
            for: proc,
            sendRestartCommand: false,
            timeout: healthPolicy.gracefulStopTimeoutSeconds
        )
    }

    public func stopSynchronouslyForAppExit() {
        isShuttingDown = true
        cancelPendingRestartTask()
        lifecycleIntent = .stopping
        stopEventStream()
        permissionMonitor?.stop()
        networkMonitor?.stop()
        clearLocalToken(emitIfChanged: false)

        guard let proc = process, proc.isRunning else { return }
        CoreProcessSupervisor.terminate(proc, client: client, restart: false, timeout: healthPolicy.gracefulStopTimeoutSeconds)
    }

    public func restart() {
        cancelPendingRestartTask()
        setIfChanged(\.crashBackoffAttempts, 0)

        guard let proc = process else {
            start()
            return
        }
        if lifecycleIntent == .restarting { return }

        lifecycleIntent = .restarting
        stopEventStream()
        clearLocalToken(emitIfChanged: true)
        setIfChanged(\.lastError, nil)
        setIfChanged(\.lastPollError, nil)
        setLifecycle(.starting)
        requestGracefulTermination(
            for: proc,
            sendRestartCommand: true,
            timeout: healthPolicy.gracefulStopTimeoutSeconds
        )
    }

    /// One-shot status refresh for an explicit retry, the end of the startup grace period and mock transports.
    /// Never schedules any periodic timer and never polls TCC/SMAppService.
    public func pollNow() {
        guard process != nil,
              lifecycleIntent == .running,
              currentGeneration > 0 else {
            return
        }

        let pollGen = currentGeneration
        guard inFlightOneShotGeneration != pollGen else { return }
        inFlightOneShotGeneration = pollGen
        let socketClient = client

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try socketClient.fetchStatus() }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.inFlightOneShotGeneration == pollGen {
                    self.inFlightOneShotGeneration = nil
                }
                guard self.currentGeneration == pollGen,
                      self.process != nil,
                      self.lifecycleIntent == .running else {
                    return
                }
                switch result {
                case .success(let payload):
                    self.handleValidatedStatusPayload(payload, generation: pollGen)
                case .failure(let error):
                    self.handlePollFailure(error, generation: pollGen)
                }
            }
        }
    }

    public func disconnectAllSessions() async throws -> Int {
        let socketClient = self.client
        let count = try await Task.detached(priority: .userInitiated) {
            try socketClient.disconnectAll().disconnected
        }.value
        if eventStream == nil {
            pollNow()
        }
        return count
    }

    public func pairClient(pin: String, name: String) async throws {
        let socketClient = self.client
        _ = try await Task.detached(priority: .userInitiated) {
            try socketClient.pairWithPin(pin, name: name)
        }.value
        if eventStream == nil {
            pollNow()
        }
    }

    public func unpairClient(uuid: String) async throws {
        let socketClient = self.client
        _ = try await Task.detached(priority: .userInitiated) {
            try socketClient.unpair(uuid: uuid)
        }.value
        if eventStream == nil {
            pollNow()
        }
    }

    public func setupInitialCredentials(username: String, password: String) async throws {
        let socketClient = self.client
        _ = try await Task.detached(priority: .userInitiated) {
            try socketClient.setupInitialCredentials(username: username, password: password)
        }.value
        if eventStream == nil {
            pollNow()
        }
    }

    public func toggleLoginItem(_ enabled: Bool) {
        let monitor = loginItemMonitor ?? SystemLoginItemMonitor()
        do {
            try monitor.setEnabled(enabled)
            setIfChanged(\.loginItemEnabled, monitor.isEnabled)
            emitEvent("loginItemChanged", data: monitor.bridgeDictionary())
        } catch {
            setIfChanged(\.lastError, MizarStrings.text("Couldn’t change Open at Login (%@)", "\(error.localizedDescription)"))
            setIfChanged(\.loginItemEnabled, monitor.isEnabled)
            emitEvent("loginItemChanged", data: monitor.bridgeDictionary())
        }
    }

    public func permissionsDictionary() -> [String: Any] {
        permissions.bridgeDictionary(coreScreenCaptureAllowed: status?.screenCaptureAllowed)
    }

    public func endpointsBridgeArray() -> [[String: Any]] {
        endpoints.enumerated().map { idx, ep in
            ep.bridgeDictionary(port: webPort, isPrimary: idx == 0)
        }
    }

    public func hostStateDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "lifecycle": lifecycle.key,
            "lifecycleLabel": lifecycle.label,
            "isRunning": lifecycle.isActive,
            "isReady": lifecycle.isReady,
            "isStreaming": {
                if case .streaming = lifecycle { return true }
                return false
            }(),
            "generation": currentGeneration,
            "activeSessionCount": status?.activeSessions ?? 0,
            "hostName": hostDisplayName,
            "webPort": webPort,
            "httpReady": status?.httpReady ?? false,
            "readiness": status?.readiness.rawValue ?? "starting",
            "shellVersion": EngineController.shellVersion,
            "bundleId": EngineController.bundleIdentifier,
            "credentialsConfigured": status?.credentialsConfigured ?? false,
            "remoteAccessEnabled": status?.remoteAccessEnabled ?? false,
            "tokenReady": tokenReady,
            "loginItemEnabled": loginItemEnabled,
            "loginItemStatus": loginItemStatusKey,
            "permissions": permissionsDictionary(),
            "endpoints": endpointsBridgeArray()
        ]
        if let instanceId = currentInstanceId {
            dict["instanceId"] = instanceId
        }
        if let pid = currentPid {
            dict["pid"] = pid
        }
        if let err = lastError {
            dict["lastError"] = err
        }
        if let tokenErr = tokenLoadError {
            dict["tokenLoadError"] = tokenErr
        }
        return dict
    }

    public func buildDiagnosticReport() -> String {
        DiagnosticsExporter.buildReport(
            appVersion: EngineController.shellVersion,
            bundleID: EngineController.bundleIdentifier,
            lifecycle: lifecycle,
            status: status,
            permissions: permissions,
            endpoints: endpoints,
            recentLogs: recentLogs,
            localToken: currentLocalAuthToken
        )
    }

    // MARK: - Event Stream Lifecycle

    private func startEventStream(generation: UInt64) {
        stopEventStream()

        guard let factory = eventStreamFactory else {
            // Legacy mock ControlTransport mode: perform a single initial fetch (no periodic timer).
            pollNow()
            return
        }

        let stream = factory(controlSocketPath, healthPolicy)
        eventStream = stream
        stream.start(initialTelemetry: isTelemetrySubscribed) { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.handleStreamEvent(event, generation: generation)
                }
            }
        }
    }

    /// A core that hangs while starting sends nothing more, so the end of the grace period has to look for itself.
    private func armStartupGrace() {
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.startupGraceWorkItem = nil
                self?.pollNow()
            }
        }
        startupGraceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + healthPolicy.startupGraceSeconds, execute: workItem)
    }

    private func endStartupGrace() {
        startupGraceWorkItem?.cancel()
        startupGraceWorkItem = nil
    }

    private func stopEventStream() {
        endStartupGrace()
        eventStream?.stop()
        eventStream = nil
        inFlightOneShotGeneration = nil
        lastStateSeq = 0
        lastPermissionRevokedSeq = 0
    }

    private func handleStreamEvent(_ event: ControlStreamEvent, generation: UInt64) {
        guard generation == currentGeneration,
              process != nil,
              lifecycleIntent == .running else {
            return
        }

        switch event {
        case .subscribed:
            // New subscription / reconnect: reset state_seq deduplication cursor.
            lastStateSeq = 0
            lastPermissionRevokedSeq = 0

        case .state(let stateSeq, let payload):
            if stateSeq > 0 {
                guard stateSeq > lastStateSeq else {
                    // Duplicate or stale state_seq -> strictly ignore (zero objectWillChange).
                    return
                }
                lastStateSeq = stateSeq
            }
            handleValidatedStatusPayload(payload, generation: generation)

        case .telemetry(let stateSeq, let telemetry):
            if stateSeq > 0 && stateSeq < lastStateSeq {
                return
            }
            applyTelemetryPayload(telemetry, generation: generation)

        case .permissionRevoked(let stateSeq, let payload):
            if stateSeq > 0 {
                guard stateSeq > lastPermissionRevokedSeq else { return }
                lastPermissionRevokedSeq = stateSeq
            }
            appendLog("[Mizar] WARN: Core reported permission revoked (\(payload.permission)): \(payload.reason)")
            if let monitor = permissionMonitor {
                monitor.handlePermissionRevoked(kind: payload.permission)
            } else {
                // Fallback when running without a PermissionMonitor (e.g., isolated unit test).
                let kind = payload.permission.lowercased()
                if kind == "screenrecording" || kind == "screen_recording" || kind == "screencapture" {
                    applyPermissions(PermissionSnapshot(
                        screenRecording: false,
                        accessibility: permissions.accessibility,
                        systemAudio: false,
                        microphoneGranted: permissions.microphoneGranted
                    ))
                } else if kind == "accessibility" {
                    applyPermissions(PermissionSnapshot(
                        screenRecording: permissions.screenRecording,
                        accessibility: false,
                        systemAudio: permissions.systemAudio,
                        microphoneGranted: permissions.microphoneGranted
                    ))
                }
            }
            emitEvent("permissionRevoked", data: [
                "permission": payload.permission,
                "reason": payload.reason
            ])

        case .pong:
            // Keepalive success NEVER mutates UI/observable state.
            break

        case .telemetryToggled:
            // Pure transport confirmation; does not mutate observable UI state.
            break

        case .connectionError(let error):
            handlePollFailure(error, generation: generation)
        }
    }

    // MARK: - Health State Machine

    private func handleValidatedStatusPayload(_ payload: EngineStatusPayload, generation: UInt64) {
        if let expectedInstanceId = currentInstanceId, payload.instanceId != expectedInstanceId {
            appendLog(
                "[Mizar] WARN: Ignoring stale/mismatched status payload (expected id=\(expectedInstanceId), got id=\(payload.instanceId), pid=\(payload.pid))"
            )
            if let expectedPid = currentPid, payload.pid != expectedPid {
                handlePollFailure(
                    ControlSocketError.contractViolation(
                        MizarStrings.text("The socket returned another core’s status (expected PID %@, received PID %@)", "\(expectedPid)", "\(payload.pid)")
                    ),
                    generation: generation
                )
            }
            return
        }
        if payload.generation != 0 && payload.generation != generation {
            appendLog(
                "[Mizar] WARN: Ignoring stale status payload from generation \(payload.generation) (current \(generation))"
            )
            return
        }
        if let expectedPid = currentPid, expectedPid > 0, payload.pid != expectedPid {
            appendLog(
                "[Mizar] WARN: Ignoring status payload with mismatched PID \(payload.pid) (expected \(expectedPid))"
            )
            handlePollFailure(
                ControlSocketError.contractViolation(
                    MizarStrings.text("Control socket PID mismatch (expected %@, received %@)", "\(expectedPid)", "\(payload.pid)")
                ),
                generation: generation
            )
            return
        }
        applyStatusPayload(payload, generation: generation)
    }

    private func applyTelemetryPayload(_ telemetry: ControlTelemetryPayload, generation: UInt64) {
        guard generation == currentGeneration,
              let current = status else {
            return
        }
        let updated = current.replacingTelemetry(
            activeSessions: telemetry.activeSessions,
            sessions: telemetry.sessions
        )
        guard updated != current else { return }
        let prevLifecycle = lifecycle
        setIfChanged(\.status, updated)
        if hasEverBecomeReady && updated.httpReady && updated.readiness == .ready && updated.localAuthTokenReady && tokenReady {
            let nextLifecycle: EngineLifecycleState = updated.activeSessions > 0
                ? .streaming(updated.activeSessions)
                : .running
            setLifecycle(nextLifecycle)
        }
        syncMenuBarPresence()
        if prevLifecycle != lifecycle || current.activeSessions != updated.activeSessions {
            emitEvent("hostStateChanged", data: hostStateDictionary())
        }
    }

    private func applyStatusPayload(_ payload: EngineStatusPayload, generation: UInt64) {
        guard generation == currentGeneration else { return }

        let prevStatus = status
        let prevLifecycle = lifecycle
        setIfChanged(\.status, payload)
        setIfChanged(\.consecutivePollFailures, 0)
        setIfChanged(\.lastPollError, nil)

        if payload.readiness == .stopping {
            syncMenuBarPresence()
            if prevStatus != payload {
                emitEvent("hostStateChanged", data: hostStateDictionary())
            }
            return
        }

        if payload.localAuthTokenReady || !payload.localAuthTokenPath.isEmpty {
            refreshLocalToken(from: payload)
        } else if currentLocalAuthToken != nil {
            clearLocalToken(emitIfChanged: false)
        }

        if !payload.httpReady || payload.readiness == .starting {
            if startupGraceWorkItem != nil {
                setIfChanged(\.lastError, nil)
                setLifecycle(.starting)
            } else {
                let msg = MizarStrings.text("Connected to the core. The HTTPS console on port %@ isn’t ready.", "\(payload.webPort)")
                setIfChanged(\.lastError, msg)
                setLifecycle(.degraded(msg))
            }
        } else if payload.readiness == .degraded {
            let msg = tokenLoadError.map { MizarStrings.text("Core started with limited functionality (%@)", "\($0)") }
                ?? MizarStrings.text("Some core services are unavailable. Check settings and logs.")
            setIfChanged(\.lastError, msg)
            setLifecycle(.degraded(msg))
        } else if !payload.localAuthTokenReady || !tokenReady {
            if startupGraceWorkItem != nil && tokenLoadError == nil {
                setLifecycle(.starting)
            } else {
                let msg = tokenLoadError.map { MizarStrings.text("Core started but couldn’t load the local authentication token (%@)", "\($0)") }
                    ?? MizarStrings.text("Core started. The local authentication token isn’t ready.")
                setIfChanged(\.lastError, msg)
                setLifecycle(.degraded(msg))
            }
        } else {
            hasEverBecomeReady = true
            endStartupGrace()
            setIfChanged(\.lastError, nil)
            let newLifecycle: EngineLifecycleState = payload.activeSessions > 0
                ? .streaming(payload.activeSessions)
                : .running
            setLifecycle(newLifecycle)
            if awaitingRecovery {
                awaitingRecovery = false
                onHostNotice?(.recovered)
            }
            for notice in activity.consume(payload) { onHostNotice?(notice) }
        }

        syncMenuBarPresence()

        if prevStatus != payload || prevLifecycle != lifecycle {
            emitEvent("hostStateChanged", data: hostStateDictionary())
        }
    }

    private func handlePollFailure(_ error: Error, generation: UInt64) {
        guard generation == currentGeneration else { return }

        setIfChanged(\.consecutivePollFailures, consecutivePollFailures + 1)
        let message = error.localizedDescription
        setIfChanged(\.lastPollError, message)

        if case ControlSocketError.contractViolation = error {
            let msg = MizarStrings.text("Control protocol validation failed (%@)", "\(message)")
            setIfChanged(\.lastError, msg)
            appendLog("[Mizar] ERROR: \(msg)")
            setLifecycle(.degraded(msg))
            emitEvent("hostStateChanged", data: hostStateDictionary())
            return
        }

        if startupGraceWorkItem != nil {
            if consecutivePollFailures == 1 {
                appendLog("[Mizar] Waiting for core IPC readiness (gen=\(generation)): \(message)")
            }
            return
        }

        if consecutivePollFailures < healthPolicy.unresponsiveFailureThreshold {
            let msg = MizarStrings.text("Core health check failed (%@/%@). %@", "\(consecutivePollFailures)", "\(healthPolicy.unresponsiveFailureThreshold)", "\(message)")
            setIfChanged(\.lastError, msg)
            appendLog("[Mizar] WARN: \(msg)")
            setLifecycle(.degraded(msg))
        } else {
            let pidText = currentPid.map { "PID \($0)" } ?? MizarStrings.text("Unknown PID")
            let msg = MizarStrings.text("Core (%@) missed %@ consecutive health checks. %@", "\(pidText)", "\(consecutivePollFailures)", "\(message)")
            setIfChanged(\.lastError, msg)
            appendLog("[Mizar] ERROR: \(msg)")
            setLifecycle(.unresponsive(msg))
        }
        emitEvent("hostStateChanged", data: hostStateDictionary())
    }

    // MARK: - Environment State Appliers

    private func applyPermissions(_ next: PermissionSnapshot) {
        guard setIfChanged(\.permissions, next) else { return }
        syncMenuBarPresence()
        emitEvent("permissionsChanged", data: permissionsDictionary())
    }

    private func applyEndpoints(_ next: [NetworkEndpoint]) {
        guard setIfChanged(\.endpoints, next) else { return }
        emitEvent("endpointsChanged", data: ["endpoints": endpointsBridgeArray()])
    }

    // MARK: - Token & Events

    private func refreshLocalToken(from payload: EngineStatusPayload) {
        let reported = payload.localAuthTokenPath.isEmpty ? nil : payload.localAuthTokenPath
        let tokenPath = LocalAuthTokenLoader.resolveTokenPath(reportedPath: reported)

        if tokenReady,
           currentLocalAuthToken != nil,
           lastLoadedTokenPath == tokenPath,
           lastLoadedTokenGeneration == payload.localAuthTokenGeneration {
            return
        }

        do {
            let loaded = try tokenLoader(tokenPath)
            setIfChanged(\.tokenLoadError, nil)
            lastLoadedTokenPath = tokenPath
            lastLoadedTokenGeneration = payload.localAuthTokenGeneration
            // A failed read clears the token. Getting the same one back is not a rotation, and the console page
            // must not be reloaded for it.
            if lastPublishedToken != loaded {
                lastPublishedToken = loaded
                currentLocalAuthToken = loaded
                setIfChanged(\.tokenReady, true)
                setIfChanged(\.tokenGeneration, tokenGeneration + 1)
                // Never include the token value inside events or logs.
                emitEvent("tokenRotated", data: [
                    "generation": tokenGeneration,
                    "coreGeneration": currentGeneration,
                    "webPort": payload.webPort
                ])
            } else {
                currentLocalAuthToken = loaded
                setIfChanged(\.tokenReady, true)
            }
        } catch {
            if currentLocalAuthToken != nil {
                clearLocalToken(emitIfChanged: false)
            }
            let message = error.localizedDescription
            if setIfChanged(\.tokenLoadError, message) {
                appendLog("[Mizar] WARN: Unable to load local auth token: \(message)")
            }
        }
    }

    private func clearLocalToken(emitIfChanged: Bool) {
        let hadToken = (currentLocalAuthToken != nil) || tokenReady
        currentLocalAuthToken = nil
        lastLoadedTokenPath = nil
        lastLoadedTokenGeneration = nil
        setIfChanged(\.tokenReady, false)
        if hadToken && emitIfChanged {
            emitEvent("hostStateChanged", data: hostStateDictionary())
        }
    }

    private func setLifecycle(_ next: EngineLifecycleState) {
        guard setIfChanged(\.lifecycle, next) else { return }
        syncMenuBarPresence()
        var payload: [String: Any] = [
            "lifecycle": next.key,
            "lifecycleLabel": next.label,
            "isRunning": next.isActive,
            "isReady": next.isReady,
            "generation": currentGeneration
        ]
        if let detail = next.detailMessage {
            payload["detail"] = detail
        }
        emitEvent("lifecycleChanged", data: payload)
    }

    private func syncMenuBarPresence() {
        let derived = MenuBarPresenceState.derive(
            lifecycle: lifecycle,
            permissionsReady: permissions.coreReady,
            pairingPending: status?.pairingPending == true
        )
        menuBarPresence.update(derived)
    }

    @discardableResult
    private func setIfChanged<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<EngineController, T>,
        _ value: T
    ) -> Bool {
        guard self[keyPath: keyPath] != value else { return false }
        self[keyPath: keyPath] = value
        return true
    }

    private func emitEvent(_ type: String, data: [String: Any]) {
        hostEvents.send(MizarHostEvent(type: type, data: data))
    }

    // MARK: - Process Termination & Timers

    private func requestGracefulTermination(
        for proc: ManagedCoreProcess,
        sendRestartCommand: Bool,
        timeout: TimeInterval
    ) {
        let actionLabel = sendRestartCommand ? "Restarting" : "Stopping"
        appendLog("[Mizar] \(actionLabel) mizar-core (PID \(proc.processIdentifier))...")
        let socketClient = client
        DispatchQueue.global(qos: .userInitiated).async {
            CoreProcessSupervisor.terminate(proc, client: socketClient, restart: sendRestartCommand, timeout: timeout)
        }
    }

    private func cancelPendingRestartTask() {
        delayedRestartWorkItem?.cancel()
        delayedRestartWorkItem = nil
    }

    private func handleProcessTermination(
        generation: UInt64,
        exitCode: Int32,
        reason: CoreTerminationReason
    ) {
        // Ignore stale termination callbacks belonging to a superseded generation.
        guard generation == currentGeneration else {
            appendLog("[Mizar] Ignoring stale termination callback for gen=\(generation) (current=\(currentGeneration), code=\(exitCode))")
            return
        }

        let intent = lifecycleIntent
        process = nil
        setIfChanged(\.currentPid, nil)
        setIfChanged(\.status, nil)
        stopEventStream()
        clearLocalToken(emitIfChanged: false)

        appendLog("[Mizar] mizar-core gen=\(generation) exited (code=\(exitCode), reason=\(reason == .exit ? "exit" : "signal"))")

        // 1. App exit or explicit stop -> always stay stopped, never auto-restart.
        if isShuttingDown || intent == .stopping {
            lifecycleIntent = .idle
            cancelPendingRestartTask()
            setIfChanged(\.lastError, nil)
            setLifecycle(.stopped)
            return
        }

        // 2. Host-initiated restart -> immediately relaunch without crash backoff.
        if intent == .restarting {
            lifecycleIntent = .idle
            setIfChanged(\.crashBackoffAttempts, 0)
            start()
            return
        }

        // 3. Core-initiated intentional restart (IPC cmd=restart or HTTP POST /api/restart).
        if reason == .exit && exitCode == CoreExitCode.restartRequested {
            lifecycleIntent = .idle
            setIfChanged(\.crashBackoffAttempts, 0)
            appendLog("[Mizar] mizar-core requested restart (code \(exitCode)); relaunching without crash backoff")
            start()
            return
        }

        // 4. Core-initiated clean shutdown (IPC cmd=shutdown, HTTP POST /api/shutdown, SIGTERM/SIGINT).
        if reason == .exit && exitCode == CoreExitCode.cleanShutdown {
            lifecycleIntent = .idle
            cancelPendingRestartTask()
            setIfChanged(\.lastError, nil)
            appendLog("[Mizar] mizar-core shut down cleanly (code 0); staying stopped")
            setLifecycle(.stopped)
            return
        }

        if reason == .exit && (exitCode == CoreExitCode.missingAsset || exitCode == CoreExitCode.invalidConfig) {
            lifecycleIntent = .idle
            cancelPendingRestartTask()
            let message = exitCode == CoreExitCode.missingAsset
                ? MizarStrings.text("Missing apps.json. Reinstall the complete Mizar.app bundle.")
                : MizarStrings.text("Can’t load settings. Check mizar.conf, data folder permissions, and startup logs.")
            setIfChanged(\.lastError, message)
            setLifecycle(.error(message))
            return
        }

        // 5. Resource / instance conflict -> actionable error, never crash-loop or pkill.
        if let conflictMsg = CoreProcessSupervisor.conflictMessage(exitCode: exitCode, generationLogs: generationLogs) {
            lifecycleIntent = .idle
            cancelPendingRestartTask()
            setIfChanged(\.lastError, conflictMsg)
            setLifecycle(.error(conflictMsg))
            appendLog("[Mizar] ERROR: \(conflictMsg)")
            return
        }

        // 6. Unexpected crash -> bounded exponential backoff with cancellable work item.
        lifecycleIntent = .idle
        if hasEverBecomeReady,
           let launchedAt = lastLaunchDate,
           Date().timeIntervalSince(launchedAt) > backoffPolicy.resetWindowSeconds {
            setIfChanged(\.crashBackoffAttempts, 0)
        }

        let attempts = crashBackoffAttempts + 1
        setIfChanged(\.crashBackoffAttempts, attempts)
        if let delay = backoffPolicy.delayForAttempt(attempts) {
            let delayText = delay == floor(delay) ? "\(Int(delay))" : String(format: "%.1f", delay)
            let msg = reason == .exit && exitCode == CoreExitCode.encoderHung
                ? MizarStrings.text("The Mac’s video encoder stopped responding. Restarting in %@ seconds…", "\(delayText)")
                : MizarStrings.text("Core exited unexpectedly (code %@). Restarting in %@ seconds…", "\(exitCode)", "\(delayText)")
            setIfChanged(\.lastError, msg)
            setLifecycle(.starting)
            appendLog("[Mizar] \(msg)")

            cancelPendingRestartTask()
            let scheduledGen = generation
            let workItem = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.delayedRestartWorkItem = nil
                    guard !self.isShuttingDown,
                          self.lifecycleIntent == .idle,
                          self.process == nil,
                          self.currentGeneration == scheduledGen else {
                        return
                    }
                    self.start(automaticRecovery: true)
                }
            }
            delayedRestartWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        } else {
            let msg = MizarStrings.text("Core exited repeatedly (code %@). Automatic restart paused. Check the logs.", "\(exitCode)")
            setIfChanged(\.lastError, msg)
            setLifecycle(.error(msg))
            appendLog("[Mizar] ERROR: \(msg)")
        }
    }

    private func ensureControlDirectory() {
        let dir = URL(fileURLWithPath: controlSocketPath).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        chmod(dir.path, 0o700)
    }

    private func ingestLogChunk(_ chunk: String, generation: UInt64) {
        let lines = chunk.split(whereSeparator: \.isNewline).map {
            DiagnosticsExporter.sanitize(String($0))
        }
        guard !lines.isEmpty else { return }
        if generation == currentGeneration {
            generationLogs.append(contentsOf: lines)
            if generationLogs.count > 80 {
                generationLogs.removeFirst(generationLogs.count - 80)
            }
        }
        recentLogs.append(contentsOf: lines)
        if recentLogs.count > maxLogLines {
            recentLogs.removeFirst(recentLogs.count - maxLogLines)
        }
    }

    private func appendLog(_ line: String) {
        recentLogs.append(DiagnosticsExporter.sanitize(line))
        if recentLogs.count > maxLogLines {
            recentLogs.removeFirst(recentLogs.count - maxLogLines)
        }
    }
}
