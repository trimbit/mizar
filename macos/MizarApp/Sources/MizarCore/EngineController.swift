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
    @Published public var loginItemEnabled: Bool = LoginItemManager.isEnabled

    private var process: Process?
    private var outputPipe: Pipe?
    private var pollTimer: Timer?
    private var stopRequested = false
    private var rapidRestartCount = 0
    private var lastLaunchDate: Date?
    private let backoffPolicy = RestartBackoffPolicy()
    private let maxLogLines = 250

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
        return "https://localhost:\(webPort)/play"
    }

    public var localhostAdminURL: URL {
        URL(string: "https://localhost:\(webPort)")!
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
        permissions = PermissionManager.currentSnapshot()
        endpoints = NetworkDiscovery.discoverEndpoints()
        loginItemEnabled = LoginItemManager.isEnabled
    }

    public func start() {
        guard process == nil else { return }

        guard let coreURL = EngineController.resolveCoreBinaryURL() else {
            let msg = "未找到核心引擎可执行文件 (mizar-core)"
            lastError = msg
            lifecycle = .error(msg)
            appendLog("[Mizar] ERROR: \(msg)")
            return
        }

        ensureControlDirectory()
        stopRequested = false
        lastError = nil
        lifecycle = .starting
        lastLaunchDate = Date()

        let proc = Process()
        proc.executableURL = coreURL
        var env = ProcessInfo.processInfo.environment
        env["MIZAR_HOST_MANAGED"] = "1"
        env["MIZAR_CONTROL_SOCKET"] = controlSocketPath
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
            startPolling()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            let msg = "启动核心引擎失败: \(error.localizedDescription)"
            lastError = msg
            lifecycle = .error(msg)
            appendLog("[Mizar] ERROR: \(msg)")
        }
    }

    public func stop() {
        stopRequested = true
        stopPolling()

        guard let proc = process else {
            lifecycle = .stopped
            status = nil
            return
        }

        appendLog("[Mizar] Stopping mizar-core (PID \(proc.processIdentifier))...")
        let socketClient = self.client
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? socketClient.requestShutdown()
            if proc.isRunning {
                proc.terminate()
            }
            let deadline = Date().addingTimeInterval(2.5)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
    }

    public func stopSynchronouslyForAppExit() {
        stopRequested = true
        stopPolling()
        guard let proc = process, proc.isRunning else { return }
        _ = try? client.requestShutdown()
        if proc.isRunning {
            proc.terminate()
        }
        let deadline = Date().addingTimeInterval(2.0)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
        }
    }

    public func restart() {
        rapidRestartCount = 0
        guard process != nil else {
            start()
            return
        }
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            if self.process == nil {
                self.start()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.start()
                }
            }
        }
    }

    public func pollNow() {
        refreshLocalEnvironment()
        guard process != nil else { return }
        let socketClient = self.client
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fetched = try? socketClient.fetchStatus()
            Task { @MainActor [weak self] in
                guard let self, self.process != nil else { return }
                if let payload = fetched {
                    self.status = payload
                    self.lastError = nil
                    if payload.activeSessions > 0 {
                        self.lifecycle = .streaming(payload.activeSessions)
                    } else {
                        self.lifecycle = .running
                    }
                }
            }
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
        } catch {
            lastError = "设置登录启动失败: \(error.localizedDescription)"
            loginItemEnabled = LoginItemManager.isEnabled
        }
    }

    public func buildDiagnosticReport() -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let bundleID = Bundle.main.bundleIdentifier ?? "io.github.trimbit.mizar"
        return DiagnosticsExporter.buildReport(
            appVersion: version,
            bundleID: bundleID,
            lifecycle: lifecycle,
            status: status,
            permissions: permissions,
            endpoints: endpoints,
            recentLogs: recentLogs
        )
    }

    private func startPolling() {
        stopPolling()
        pollNow()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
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
        stopPolling()

        appendLog("[Mizar] mizar-core exited with code \(exitCode)")

        if stopRequested {
            lifecycle = .stopped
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
            lifecycle = .starting
            appendLog("[Mizar] \(msg)")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !self.stopRequested else { return }
                self.start()
            }
        } else {
            let msg = "核心服务连续异常退出 (code \(exitCode))，已停止自动重启，请查看日志。"
            lastError = msg
            lifecycle = .error(msg)
            appendLog("[Mizar] ERROR: \(msg)")
        }
    }

    private func ensureControlDirectory() {
        let dir = URL(fileURLWithPath: controlSocketPath).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        chmod(dir.path, 0o700)
    }

    private func ingestLogChunk(_ chunk: String) {
        let lines = chunk.split(whereSeparator: \.isNewline).map(String.init)
        guard !lines.isEmpty else { return }
        recentLogs.append(contentsOf: lines)
        if recentLogs.count > maxLogLines {
            recentLogs.removeFirst(recentLogs.count - maxLogLines)
        }
    }

    private func appendLog(_ line: String) {
        recentLogs.append(line)
        if recentLogs.count > maxLogLines {
            recentLogs.removeFirst(recentLogs.count - maxLogLines)
        }
    }
}
