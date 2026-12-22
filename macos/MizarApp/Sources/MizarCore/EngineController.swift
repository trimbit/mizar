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
    @Published public private(set) var permissions: PermissionSnapshot = PermissionManager.currentSnapshot()
    @Published public private(set) var endpoints: [NetworkEndpoint] = NetworkDiscovery.discoverEndpoints()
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
    @Published public var loginItemEnabled: Bool = LoginItemManager.isEnabled

    /// Kept in memory only; never logged, never persisted to UserDefaults/cookies/localStorage.
    public private(set) var currentLocalAuthToken: String?

    public let hostEvents = PassthroughSubject<MizarHostEvent, Never>()
    public var onHostNotice: ((HostNotice) -> Void)?
    private var activity = HostActivity()
    private var awaitingRecovery = false

    private var process: ManagedCoreProcess?
    private let healthPoller = EngineHealthPoller()
    private var lifecycleIntent: LifecycleIntent = .idle
    private var lastLaunchDate: Date?
    private var hasEverBecomeReady = false
    private var isShuttingDown = false
    private var delayedRestartWorkItem: DispatchWorkItem?
    private var generationLogs: [String] = []
    private let backoffPolicy: RestartBackoffPolicy
    private let healthPolicy: EngineHealthPolicy
    private let maxLogLines = 300

    public let controlSocketPath: String
    private let lockFilePath: String?
    private let client: ControlTransport
    private let processLauncher: CoreProcessLauncher
    private let coreBinaryResolver: () -> URL?
    private let tokenLoader: (String) throws -> String
    private let clock: () -> Date
    private let shouldRefreshLocalEnvironment: Bool

    public init(
        controlSocketPath: String? = nil,
        lockFilePath: String? = nil,
        transport: ControlTransport? = nil,
        processLauncher: CoreProcessLauncher? = nil,
        coreBinaryResolver: (() -> URL?)? = nil,
        tokenLoader: ((String) throws -> String)? = nil,
        backoffPolicy: RestartBackoffPolicy = RestartBackoffPolicy(),
        healthPolicy: EngineHealthPolicy = EngineHealthPolicy(),
        clock: @escaping () -> Date = Date.init,
        refreshEnvironment: Bool = true
    ) {
        let sockPath = controlSocketPath ?? EngineController.defaultControlSocketPath()
        self.controlSocketPath = sockPath
        self.lockFilePath = lockFilePath
        self.client = transport ?? ControlSocketClient(socketPath: sockPath)
        self.processLauncher = processLauncher ?? CoreProcessSupervisor.launch
        self.coreBinaryResolver = coreBinaryResolver ?? EngineController.resolveCoreBinaryURL
        self.tokenLoader = tokenLoader ?? { path in
            try LocalAuthTokenLoader.loadToken(from: path)
        }
        self.backoffPolicy = backoffPolicy
        self.healthPolicy = healthPolicy
        self.clock = clock
        self.shouldRefreshLocalEnvironment = refreshEnvironment
        if refreshEnvironment {
            refreshLocalEnvironment()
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

    public func refreshLocalEnvironment() {
        guard shouldRefreshLocalEnvironment else { return }

        let newPermissions = PermissionManager.currentSnapshot()
        if newPermissions != permissions {
            permissions = newPermissions
            emitEvent("permissionsChanged", data: permissionsDictionary())
        }

        let newEndpoints = NetworkDiscovery.discoverEndpoints()
        if newEndpoints != endpoints {
            endpoints = newEndpoints
            emitEvent("endpointsChanged", data: ["endpoints": endpointsBridgeArray()])
        }

        let newLoginEnabled = LoginItemManager.isEnabled
        if newLoginEnabled != loginItemEnabled {
            loginItemEnabled = newLoginEnabled
        }
    }

    public func start() {
        start(automaticRecovery: false)
    }

    private func start(automaticRecovery: Bool) {
        guard process == nil, !isShuttingDown else { return }
        awaitingRecovery = automaticRecovery

        cancelPendingRestartTask()

        guard let coreURL = coreBinaryResolver() else {
            let msg = MizarStrings.text("Core executable missing (mizar-core)")
            lastError = msg
            setLifecycle(.error(msg))
            appendLog("[Mizar] ERROR: \(msg)")
            return
        }

        if let conflictMsg = CoreProcessSupervisor.preflight(client: client, controlSocketPath: controlSocketPath, lockFilePath: lockFilePath) {
            lastError = conflictMsg
            setLifecycle(.error(conflictMsg))
            appendLog("[Mizar] ERROR: \(conflictMsg)")
            return
        }

        ensureControlDirectory()

        currentGeneration += 1
        let gen = currentGeneration
        let instanceId = "mizar-g\(gen)-\(UUID().uuidString.prefix(8).lowercased())"

        lifecycleIntent = .running
        currentInstanceId = instanceId
        currentPid = nil
        status = nil
        hasEverBecomeReady = false
        consecutivePollFailures = 0
        lastPollError = nil
        lastError = nil
        tokenLoadError = nil
        generationLogs.removeAll(keepingCapacity: true)
        clearLocalToken(emitIfChanged: false)
        setLifecycle(.starting)
        lastLaunchDate = clock()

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
            self.currentPid = proc.processIdentifier
            appendLog("[Mizar] Started mizar-core gen=\(gen) id=\(instanceId) (PID \(proc.processIdentifier)) from \(coreURL.path)")
            startPolling(interval: healthPolicy.startingPollInterval, generation: gen)
        } catch {
            lifecycleIntent = .idle
            currentInstanceId = nil
            currentPid = nil
            let msg = MizarStrings.text("Couldn’t start Mizar Core (%@)", "\(error.localizedDescription)")
            lastError = msg
            setLifecycle(.error(msg))
            appendLog("[Mizar] ERROR: \(msg)")
        }
    }

    public func stop() {
        cancelPendingRestartTask()
        lifecycleIntent = .stopping
        healthPoller.stop()
        clearLocalToken(emitIfChanged: true)

        guard let proc = process else {
            lifecycleIntent = .idle
            status = nil
            currentPid = nil
            currentInstanceId = nil
            lastError = nil
            lastPollError = nil
            consecutivePollFailures = 0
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
        healthPoller.stop()
        clearLocalToken(emitIfChanged: false)

        guard let proc = process, proc.isRunning else { return }
        CoreProcessSupervisor.terminate(proc, client: client, restart: false, timeout: healthPolicy.gracefulStopTimeoutSeconds)
    }

    public func restart() {
        cancelPendingRestartTask()
        crashBackoffAttempts = 0

        guard let proc = process else {
            start()
            return
        }
        if lifecycleIntent == .restarting { return }

        lifecycleIntent = .restarting
        healthPoller.stop()
        clearLocalToken(emitIfChanged: true)
        lastError = nil
        lastPollError = nil
        setLifecycle(.starting)
        requestGracefulTermination(
            for: proc,
            sendRestartCommand: true,
            timeout: healthPolicy.gracefulStopTimeoutSeconds
        )
    }

    public func pollNow() {
        refreshLocalEnvironment()
        guard process != nil,
              lifecycleIntent == .running,
              currentGeneration > 0 else {
            return
        }

        let pollGen = currentGeneration
        let expectedInstanceId = currentInstanceId
        let expectedPid = currentPid
        healthPoller.fetch(client: client, generation: pollGen) { [weak self] result in
            guard let self, self.currentGeneration == pollGen, self.process != nil,
                  self.lifecycleIntent == .running else { return }
            switch result {
            case .success(let payload):
                if let expectedInstanceId, payload.instanceId != expectedInstanceId {
                    self.appendLog(
                        "[Mizar] WARN: Ignoring stale/mismatched status payload (expected id=\(expectedInstanceId), got id=\(payload.instanceId), pid=\(payload.pid))"
                    )
                    if let expectedPid, payload.pid != expectedPid {
                        self.handlePollFailure(
                            ControlSocketError.contractViolation(
                                MizarStrings.text("The socket returned another core’s status (expected PID %@, received PID %@)", "\(expectedPid)", "\(payload.pid)")
                            ),
                            generation: pollGen
                        )
                    }
                    return
                }
                if payload.generation != 0 && payload.generation != pollGen {
                    self.appendLog(
                        "[Mizar] WARN: Ignoring stale status payload from generation \(payload.generation) (current \(pollGen))"
                    )
                    return
                }
                if let expectedPid, expectedPid > 0, payload.pid != expectedPid {
                    self.appendLog(
                        "[Mizar] WARN: Ignoring status payload with mismatched PID \(payload.pid) (expected \(expectedPid))"
                    )
                    self.handlePollFailure(
                        ControlSocketError.contractViolation(
                            MizarStrings.text("Control socket PID mismatch (expected %@, received %@)", "\(expectedPid)", "\(payload.pid)")
                        ),
                        generation: pollGen
                    )
                    return
                }
                self.applyStatusPayload(payload, generation: pollGen)

            case .failure(let error):
                self.handlePollFailure(error, generation: pollGen)
            }
        }
    }

    public func retryTokenLoad() {
        guard let payload = status else {
            pollNow()
            return
        }
        refreshLocalToken(from: payload)
        if currentGeneration > 0 && lifecycleIntent == .running {
            applyStatusPayload(payload, generation: currentGeneration)
        }
    }

    public func disconnectAllSessions() async throws -> Int {
        let socketClient = self.client
        let count = try await Task.detached(priority: .userInitiated) {
            try socketClient.disconnectAll().disconnected
        }.value
        pollNow()
        return count
    }

    public func pairClient(pin: String, name: String) async throws {
        let socketClient = self.client
        _ = try await Task.detached(priority: .userInitiated) {
            try socketClient.pairWithPin(pin, name: name)
        }.value
        pollNow()
    }

    public func unpairClient(uuid: String) async throws {
        let socketClient = self.client
        _ = try await Task.detached(priority: .userInitiated) {
            try socketClient.unpair(uuid: uuid)
        }.value
        pollNow()
    }

    public func setupInitialCredentials(username: String, password: String) async throws {
        let socketClient = self.client
        _ = try await Task.detached(priority: .userInitiated) {
            try socketClient.setupInitialCredentials(username: username, password: password)
        }.value
        pollNow()
    }

    public func toggleLoginItem(_ enabled: Bool) {
        do {
            try LoginItemManager.setEnabled(enabled)
            loginItemEnabled = LoginItemManager.isEnabled
            emitEvent("loginItemChanged", data: LoginItemManager.bridgeDictionary())
        } catch {
            lastError = MizarStrings.text("Couldn’t change Open at Login (%@)", "\(error.localizedDescription)")
            loginItemEnabled = LoginItemManager.isEnabled
            emitEvent("loginItemChanged", data: LoginItemManager.bridgeDictionary())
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
            "loginItemStatus": LoginItemManager.statusKey,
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

    private func startPolling(interval: TimeInterval, generation: UInt64, pollImmediately: Bool = true) {
        healthPoller.schedule(interval: interval) { [weak self] in
            guard let self, self.currentGeneration == generation, self.lifecycleIntent == .running else { return }
            self.pollNow()
        }
        if pollImmediately { pollNow() }
    }

    // MARK: - Health State Machine

    private func applyStatusPayload(_ payload: EngineStatusPayload, generation: UInt64) {
        guard generation == currentGeneration else { return }

        let prevStatus = status
        let prevLifecycle = lifecycle
        status = payload
        consecutivePollFailures = 0
        lastPollError = nil

        if payload.readiness == .stopping {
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

        let elapsed = lastLaunchDate.map { clock().timeIntervalSince($0) } ?? healthPolicy.startupGraceSeconds

        if !payload.httpReady || payload.readiness == .starting {
            if !hasEverBecomeReady && elapsed < healthPolicy.startupGraceSeconds {
                lastError = nil
                setLifecycle(.starting)
            } else {
                let msg = MizarStrings.text("Connected to the core. The HTTPS console on port %@ isn’t ready.", "\(payload.webPort)")
                lastError = msg
                setLifecycle(.degraded(msg))
            }
        } else if payload.readiness == .degraded {
            let msg = tokenLoadError.map { MizarStrings.text("Core started with limited functionality (%@)", "\($0)") }
                ?? MizarStrings.text("Some core services are unavailable. Check settings and logs.")
            lastError = msg
            setLifecycle(.degraded(msg))
        } else if !payload.localAuthTokenReady || !tokenReady {
            if !hasEverBecomeReady && elapsed < healthPolicy.startupGraceSeconds && tokenLoadError == nil {
                setLifecycle(.starting)
            } else {
                let msg = tokenLoadError.map { MizarStrings.text("Core started but couldn’t load the local authentication token (%@)", "\($0)") }
                    ?? MizarStrings.text("Core started. The local authentication token isn’t ready.")
                lastError = msg
                setLifecycle(.degraded(msg))
            }
        } else {
            hasEverBecomeReady = true
            lastError = nil
            let newLifecycle: EngineLifecycleState = payload.activeSessions > 0
                ? .streaming(payload.activeSessions)
                : .running
            setLifecycle(newLifecycle)
            if awaitingRecovery {
                awaitingRecovery = false
                onHostNotice?(.recovered)
            }
            for notice in activity.consume(payload) { onHostNotice?(notice) }

            // Slow polling slightly once engine & token are ready to keep CPU usage minimal.
            if healthPoller.interval < healthPolicy.steadyPollInterval {
                startPolling(interval: healthPolicy.steadyPollInterval, generation: generation, pollImmediately: false)
            }
        }

        if prevStatus != payload || prevLifecycle != lifecycle {
            emitEvent("hostStateChanged", data: hostStateDictionary())
        }
    }

    private func handlePollFailure(_ error: Error, generation: UInt64) {
        guard generation == currentGeneration else { return }

        consecutivePollFailures += 1
        let message = error.localizedDescription
        lastPollError = message

        if case ControlSocketError.contractViolation = error {
            let msg = MizarStrings.text("Control protocol validation failed (%@)", "\(message)")
            lastError = msg
            appendLog("[Mizar] ERROR: \(msg)")
            setLifecycle(.degraded(msg))
            emitEvent("hostStateChanged", data: hostStateDictionary())
            return
        }

        let elapsed = lastLaunchDate.map { clock().timeIntervalSince($0) } ?? healthPolicy.startupGraceSeconds
        if !hasEverBecomeReady && elapsed < healthPolicy.startupGraceSeconds {
            if consecutivePollFailures == 1 {
                appendLog("[Mizar] Waiting for core IPC readiness (gen=\(generation)): \(message)")
            }
            return
        }

        if consecutivePollFailures < healthPolicy.unresponsiveFailureThreshold {
            let msg = MizarStrings.text("Core health check failed (%@/%@). %@", "\(consecutivePollFailures)", "\(healthPolicy.unresponsiveFailureThreshold)", "\(message)")
            lastError = msg
            appendLog("[Mizar] WARN: \(msg)")
            setLifecycle(.degraded(msg))
        } else {
            let pidText = currentPid.map { "PID \($0)" } ?? MizarStrings.text("Unknown PID")
            let msg = MizarStrings.text("Core (%@) missed %@ consecutive health checks. %@", "\(pidText)", "\(consecutivePollFailures)", "\(message)")
            lastError = msg
            appendLog("[Mizar] ERROR: \(msg)")
            setLifecycle(.unresponsive(msg))
        }
        emitEvent("hostStateChanged", data: hostStateDictionary())
    }

    // MARK: - Token & Events

    private func refreshLocalToken(from payload: EngineStatusPayload) {
        let reported = payload.localAuthTokenPath.isEmpty ? nil : payload.localAuthTokenPath
        let tokenPath = LocalAuthTokenLoader.resolveTokenPath(reportedPath: reported)
        do {
            let loaded = try tokenLoader(tokenPath)
            tokenLoadError = nil
            if currentLocalAuthToken != loaded {
                currentLocalAuthToken = loaded
                tokenReady = true
                tokenGeneration += 1
                // Never include the token value inside events or logs.
                emitEvent("tokenRotated", data: [
                    "generation": tokenGeneration,
                    "coreGeneration": currentGeneration,
                    "webPort": payload.webPort
                ])
            }
        } catch {
            if currentLocalAuthToken != nil {
                clearLocalToken(emitIfChanged: false)
            }
            let message = error.localizedDescription
            if tokenLoadError != message {
                tokenLoadError = message
                appendLog("[Mizar] WARN: Unable to load local auth token: \(message)")
            }
        }
    }

    private func clearLocalToken(emitIfChanged: Bool) {
        let hadToken = (currentLocalAuthToken != nil) || tokenReady
        currentLocalAuthToken = nil
        tokenReady = false
        if hadToken && emitIfChanged {
            emitEvent("hostStateChanged", data: hostStateDictionary())
        }
    }

    private func setLifecycle(_ next: EngineLifecycleState) {
        guard next != lifecycle else { return }
        lifecycle = next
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
        currentPid = nil
        status = nil
        healthPoller.stop()
        clearLocalToken(emitIfChanged: false)

        appendLog("[Mizar] mizar-core gen=\(generation) exited (code=\(exitCode), reason=\(reason == .exit ? "exit" : "signal"))")

        // 1. App exit or explicit stop -> always stay stopped, never auto-restart.
        if isShuttingDown || intent == .stopping {
            lifecycleIntent = .idle
            cancelPendingRestartTask()
            lastError = nil
            setLifecycle(.stopped)
            return
        }

        // 2. Host-initiated restart -> immediately relaunch without crash backoff.
        if intent == .restarting {
            lifecycleIntent = .idle
            crashBackoffAttempts = 0
            start()
            return
        }

        // 3. Core-initiated intentional restart (IPC cmd=restart or HTTP POST /api/restart).
        if reason == .exit && exitCode == CoreExitCode.restartRequested {
            lifecycleIntent = .idle
            crashBackoffAttempts = 0
            appendLog("[Mizar] mizar-core requested restart (code \(exitCode)); relaunching without crash backoff")
            start()
            return
        }

        // 4. Core-initiated clean shutdown (IPC cmd=shutdown, HTTP POST /api/shutdown, SIGTERM/SIGINT).
        if reason == .exit && exitCode == CoreExitCode.cleanShutdown {
            lifecycleIntent = .idle
            cancelPendingRestartTask()
            lastError = nil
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
            lastError = message
            setLifecycle(.error(message))
            return
        }

        // 5. Resource / instance conflict -> actionable error, never crash-loop or pkill.
        if let conflictMsg = CoreProcessSupervisor.conflictMessage(exitCode: exitCode, generationLogs: generationLogs) {
            lifecycleIntent = .idle
            cancelPendingRestartTask()
            lastError = conflictMsg
            setLifecycle(.error(conflictMsg))
            appendLog("[Mizar] ERROR: \(conflictMsg)")
            return
        }

        // 6. Unexpected crash -> bounded exponential backoff with cancellable work item.
        lifecycleIntent = .idle
        if hasEverBecomeReady,
           let launchedAt = lastLaunchDate,
           clock().timeIntervalSince(launchedAt) > backoffPolicy.resetWindowSeconds {
            crashBackoffAttempts = 0
        }

        crashBackoffAttempts += 1
        if let delay = backoffPolicy.delayForAttempt(crashBackoffAttempts) {
            let delayText = delay == floor(delay) ? "\(Int(delay))" : String(format: "%.1f", delay)
            let msg = MizarStrings.text("Core exited unexpectedly (code %@). Restarting in %@ seconds…", "\(exitCode)", "\(delayText)")
            lastError = msg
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
            lastError = msg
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
