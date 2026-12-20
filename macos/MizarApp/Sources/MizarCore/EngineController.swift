import AppKit
import Combine
import Foundation

@MainActor
public final class EngineController: ObservableObject {
    @Published public private(set) var lifecycle: EngineLifecycleState = .stopped
    @Published public private(set) var status: EngineStatusPayload?
    @Published public private(set) var permissions: PermissionSnapshot = PermissionManager.currentSnapshot()
    @Published public private(set) var endpoints: [NetworkEndpoint] = NetworkDiscovery.discoverEndpoints()
    @Published public private(set) var recentLogs: [String] = []
    @Published public private(set) var lastError: String?
    @Published public private(set) var tokenReady: Bool = false
    @Published public private(set) var tokenLoadError: String?
    @Published public private(set) var tokenGeneration: Int = 0
    @Published public var loginItemEnabled: Bool = LoginItemManager.isEnabled

    /// Kept in memory only; never logged, never persisted to UserDefaults/cookies/localStorage.
    public private(set) var currentLocalAuthToken: String?

    public let hostEvents = PassthroughSubject<MizarHostEvent, Never>()

    private var process: Process?
    private var outputPipe: Pipe?
    private var pollTimer: Timer?
    private var pollInterval: TimeInterval = 1.5
    private var stopRequested = false
    private var pendingRestart = false
    private var rapidRestartCount = 0
    private var lastLaunchDate: Date?
    private var lastPollInFlight = false
    private var isShuttingDown = false
    private let backoffPolicy = RestartBackoffPolicy()
    private let maxLogLines = 300

    public let controlSocketPath: String
    private let client: ControlSocketClient

    public init(controlSocketPath: String? = nil) {
        let sockPath = controlSocketPath ?? EngineController.defaultControlSocketPath()
        self.controlSocketPath = sockPath
        self.client = ControlSocketClient(socketPath: sockPath)
        refreshLocalEnvironment()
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
            for candidate in ["mizar-core", "lumen", "sunshine"] {
                let url = execDir.appendingPathComponent(candidate)
                if fm.isExecutableFile(atPath: url.path) {
                    return url
                }
            }
        }

        // Development fallback when launched via `swift run` inside macos/MizarApp
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        for rel in ["build/lumen", "../../build/lumen"] {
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
        status?.webPort ?? 47990
    }

    public var hostDisplayName: String {
        if let name = status?.hostName, !name.isEmpty {
            return name
        }
        return Host.current().localizedName ?? "Mac"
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
        guard process == nil else { return }

        guard let coreURL = EngineController.resolveCoreBinaryURL() else {
            let msg = "未找到核心引擎可执行文件 (mizar-core)"
            lastError = msg
            setLifecycle(.error(msg))
            appendLog("[Mizar] ERROR: \(msg)")
            return
        }

        ensureControlDirectory()
        stopRequested = false
        pendingRestart = false
        lastError = nil
        tokenLoadError = nil
        clearLocalToken(emitIfChanged: false)
        setLifecycle(.starting)
        lastLaunchDate = Date()

        let proc = Process()
        proc.executableURL = coreURL
        var env = ProcessInfo.processInfo.environment
        env["MIZAR_HOST_MANAGED"] = "1"
        env["MIZAR_CONTROL_SOCKET"] = controlSocketPath
        if let explicitTokenFile = env["MIZAR_LOCAL_TOKEN_FILE"], explicitTokenFile.isEmpty {
            env.removeValue(forKey: "MIZAR_LOCAL_TOKEN_FILE")
        }
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else {
                return
            }
            Task { @MainActor [weak self] in
                self?.ingestLogChunk(chunk)
            }
        }

        proc.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                self?.handleProcessTermination(exitCode: terminated.terminationStatus)
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.outputPipe = pipe
            appendLog("[Mizar] Started mizar-core (PID \(proc.processIdentifier)) from \(coreURL.path)")
            startPolling(interval: 0.6)
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            let msg = "启动核心引擎失败: \(error.localizedDescription)"
            lastError = msg
            setLifecycle(.error(msg))
            appendLog("[Mizar] ERROR: \(msg)")
        }
    }

    public func stop() {
        pendingRestart = false
        stopRequested = true
        stopPolling()
        clearLocalToken(emitIfChanged: true)

        guard let proc = process else {
            setLifecycle(.stopped)
            status = nil
            return
        }

        requestGracefulTermination(for: proc, timeout: 3.0)
    }

    public func stopSynchronouslyForAppExit() {
        isShuttingDown = true
        pendingRestart = false
        stopRequested = true
        stopPolling()
        clearLocalToken(emitIfChanged: false)

        guard let proc = process, proc.isRunning else { return }
        _ = try? client.requestShutdown()
        if proc.isRunning {
            proc.terminate()
        }
        let deadline = Date().addingTimeInterval(3.0)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
        }
    }

    public func restart() {
        rapidRestartCount = 0
        guard let proc = process else {
            start()
            return
        }
        if pendingRestart { return }
        pendingRestart = true
        stopRequested = true
        stopPolling()
        clearLocalToken(emitIfChanged: true)
        setLifecycle(.starting)
        requestGracefulTermination(for: proc, timeout: 3.0)
    }

    public func pollNow() {
        refreshLocalEnvironment()
        guard process != nil, !lastPollInFlight else { return }
        lastPollInFlight = true
        let socketClient = self.client
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fetched = try? socketClient.fetchStatus()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastPollInFlight = false
                guard self.process != nil else { return }
                if let payload = fetched {
                    self.applyStatusPayload(payload)
                }
            }
        }
    }

    public func retryTokenLoad() {
        guard let payload = status else {
            pollNow()
            return
        }
        refreshLocalToken(from: payload)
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
            lastError = "设置登录启动失败: \(error.localizedDescription)"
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
            "isStreaming": {
                if case .streaming = lifecycle { return true }
                return false
            }(),
            "activeSessionCount": status?.activeSessions ?? 0,
            "hostName": hostDisplayName,
            "webPort": webPort,
            "shellVersion": EngineController.shellVersion,
            "bundleId": EngineController.bundleIdentifier,
            "credentialsConfigured": status?.credentialsConfigured ?? false,
            "tokenReady": tokenReady,
            "loginItemEnabled": loginItemEnabled,
            "loginItemStatus": LoginItemManager.statusKey,
            "permissions": permissionsDictionary(),
            "endpoints": endpointsBridgeArray()
        ]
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
            recentLogs: recentLogs
        )
    }

    private func applyStatusPayload(_ payload: EngineStatusPayload) {
        let prevStatus = status
        status = payload
        lastError = nil

        let newLifecycle: EngineLifecycleState = payload.activeSessions > 0
            ? .streaming(payload.activeSessions)
            : .running
        setLifecycle(newLifecycle)

        refreshLocalToken(from: payload)

        // Slow polling slightly once engine & token are ready to keep CPU usage minimal.
        if tokenReady && pollInterval < 1.5 {
            startPolling(interval: 1.5)
        }

        if prevStatus != payload {
            emitEvent("hostStateChanged", data: hostStateDictionary())
        }
    }

    private func refreshLocalToken(from payload: EngineStatusPayload) {
        let tokenPath = LocalAuthTokenLoader.resolveTokenPath(reportedPath: payload.localAuthTokenPath)
        do {
            let loaded = try LocalAuthTokenLoader.loadToken(from: tokenPath)
            tokenLoadError = nil
            if currentLocalAuthToken != loaded {
                currentLocalAuthToken = loaded
                tokenReady = true
                tokenGeneration += 1
                // Never include the token value inside events or logs.
                emitEvent("tokenRotated", data: [
                    "generation": tokenGeneration,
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
        emitEvent("lifecycleChanged", data: [
            "lifecycle": next.key,
            "lifecycleLabel": next.label,
            "isRunning": next.isActive
        ])
    }

    private func emitEvent(_ type: String, data: [String: Any]) {
        hostEvents.send(MizarHostEvent(type: type, data: data))
    }

    private func requestGracefulTermination(for proc: Process, timeout: TimeInterval) {
        appendLog("[Mizar] Stopping mizar-core (PID \(proc.processIdentifier))...")
        let socketClient = self.client
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? socketClient.requestShutdown()
            if proc.isRunning {
                proc.terminate()
            }
            let deadline = Date().addingTimeInterval(timeout)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
    }

    private func startPolling(interval: TimeInterval) {
        stopPolling()
        pollInterval = interval
        pollNow()
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollNow()
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func handleProcessTermination(exitCode: Int32) {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        process = nil
        status = nil
        lastPollInFlight = false
        stopPolling()
        clearLocalToken(emitIfChanged: false)

        appendLog("[Mizar] mizar-core exited with code \(exitCode)")

        if pendingRestart && !isShuttingDown {
            pendingRestart = false
            stopRequested = false
            start()
            return
        }

        if stopRequested || isShuttingDown {
            setLifecycle(.stopped)
            return
        }

        if let launchedAt = lastLaunchDate,
           Date().timeIntervalSince(launchedAt) > backoffPolicy.resetWindowSeconds {
            rapidRestartCount = 0
        }

        rapidRestartCount += 1
        if let delay = backoffPolicy.delayForAttempt(rapidRestartCount) {
            let msg = "核心服务异常退出 (\(exitCode))，\(Int(delay)) 秒后自动恢复..."
            lastError = msg
            setLifecycle(.starting)
            appendLog("[Mizar] \(msg)")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !self.stopRequested, !self.isShuttingDown else { return }
                self.start()
            }
        } else {
            let msg = "核心服务连续异常退出 (code \(exitCode))，已停止自动重启，请查看日志。"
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

    private func ingestLogChunk(_ chunk: String) {
        let lines = chunk.split(whereSeparator: \.isNewline).map {
            DiagnosticsExporter.sanitize(String($0))
        }
        guard !lines.isEmpty else { return }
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
