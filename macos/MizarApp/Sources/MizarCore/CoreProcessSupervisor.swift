import Darwin
import Foundation

public enum CoreTerminationReason: Equatable, Sendable {
    case exit
    case uncaughtSignal
}

public protocol ManagedCoreProcess: AnyObject, Sendable {
    var processIdentifier: Int32 { get }
    var isRunning: Bool { get }
    func terminate()
    func forceKill()
}

public struct CoreLaunchRequest: Sendable {
    public let executableURL: URL
    public let environment: [String: String]
    public let generation: UInt64
    public let instanceId: String

    public init(
        executableURL: URL,
        environment: [String: String],
        generation: UInt64,
        instanceId: String
    ) {
        self.executableURL = executableURL
        self.environment = environment
        self.generation = generation
        self.instanceId = instanceId
    }
}

public typealias CoreProcessLauncher = (
    _ request: CoreLaunchRequest,
    _ onOutput: @escaping @Sendable (String) -> Void,
    _ onExit: @escaping @Sendable (Int32, CoreTerminationReason) -> Void
) throws -> ManagedCoreProcess

private final class SystemManagedCoreProcess: ManagedCoreProcess, @unchecked Sendable {
    private let process: Process
    private let outputPipe: Pipe

    init(
        request: CoreLaunchRequest,
        onOutput: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32, CoreTerminationReason) -> Void
    ) throws {
        let proc = Process()
        proc.executableURL = request.executableURL
        proc.environment = request.environment

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if let chunk = String(data: data, encoding: .utf8) {
                onOutput(chunk)
            }
        }

        proc.terminationHandler = { terminated in
            pipe.fileHandleForReading.readabilityHandler = nil
            let reason: CoreTerminationReason = terminated.terminationReason == .uncaughtSignal
                ? .uncaughtSignal
                : .exit
            onExit(terminated.terminationStatus, reason)
        }

        do {
            try proc.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            throw error
        }

        self.process = proc
        self.outputPipe = pipe
    }

    var processIdentifier: Int32 {
        process.processIdentifier
    }

    var isRunning: Bool {
        process.isRunning
    }

    func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }

    func forceKill() {
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }

    deinit {
        outputPipe.fileHandleForReading.readabilityHandler = nil
    }
}

enum CoreProcessSupervisor {
    static let launch: CoreProcessLauncher = { request, output, exit in
        try SystemManagedCoreProcess(request: request, onOutput: output, onExit: exit)
    }

    static func terminate(_ proc: ManagedCoreProcess, client: ControlTransport, restart: Bool, timeout: TimeInterval) {
        guard proc.isRunning else { return }
        if restart {
            _ = try? client.requestRestart()
        } else {
            _ = try? client.requestShutdown()
        }
        let ipcGraceDeadline = Date().addingTimeInterval(min(0.4, timeout))
        while proc.isRunning && Date() < ipcGraceDeadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if proc.isRunning {
            proc.terminate()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if proc.isRunning {
            proc.forceKill()
        }
    }

    // MARK: - Pre-Flight & Conflict Classification

    static func preflight(client: ControlTransport, controlSocketPath: String, lockFilePath: String?) -> String? {
        switch client.probeSocketOccupation() {
        case .available:
            break
        case .occupiedByLiveCore(let pid, let instanceId):
            return "控制套接字已被其他运行中的 Mizar 核心占用 (PID \(pid), 实例 \(instanceId))，请先退出该实例后再启动。"
        case .occupiedByUnknownProcess:
            return "控制套接字 \(controlSocketPath) 已被其他进程占用，请先关闭占用进程或使用隔离控制套接字路径。"
        case .nonSocketPath:
            return "控制套接字路径 \(controlSocketPath) 已被非套接字文件占用，请清理后重试。"
        }

        if let lockPath = lockFilePath, let holderPid = probeOccupiedLockFile(at: lockPath) {
            return "Mizar 实例锁 (\(lockPath)) 已被其他进程占用 (PID \(holderPid))，请先退出已有实例。"
        }

        return nil
    }

    private static func probeOccupiedLockFile(at path: String) -> String? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            _ = flock(fd, LOCK_UN)
            return nil
        }
        guard errno == EWOULDBLOCK else { return nil }

        var buf = [CChar](repeating: 0, count: 64)
        let n = read(fd, &buf, buf.count - 1)
        if n > 0 {
            let raw = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty {
                return raw
            }
        }
        return "unknown"
    }

    static func conflictMessage(exitCode: Int32, generationLogs: [String]) -> String? {
        if exitCode == CoreExitCode.instanceConflict {
            return "控制套接字或实例锁已被其他 Mizar 实例占用 (code \(exitCode))，请先退出冲突实例后重试。"
        }

        for line in generationLogs.reversed() {
            if line.contains("Another instance of ") && line.contains("is already running") {
                return "检测到另一个 Mizar 实例正在运行（\(line)），请先退出已有实例，切勿强行覆盖运行中实例。"
            }
            if line.contains("Local control socket is already in use") {
                return "控制套接字已被其他活跃进程占用，请先退出冲突实例或更换隔离套接字路径。"
            }
            if line.contains("Address already in use") || line.contains("address already in use") {
                return "Mizar 监听端口已被其他进程占用（\(line)），请释放冲突端口或在配置中修改端口后重试。"
            }
        }
        return nil
    }
}
