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
        let clampedTimeout = max(0, timeout)
        let totalDeadline = Date().addingTimeInterval(clampedTimeout)
        if restart {
            _ = try? client.requestRestart()
        } else {
            _ = try? client.requestShutdown()
        }
        let ipcGraceSlice = min(0.4, clampedTimeout * 0.4)
        let ipcGraceDeadline = min(Date().addingTimeInterval(ipcGraceSlice), totalDeadline)
        while proc.isRunning && Date() < ipcGraceDeadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if proc.isRunning {
            proc.terminate()
        }
        while proc.isRunning && Date() < totalDeadline {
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
            return MizarStrings.text("Another Mizar core owns the socket (PID %@, instance %@). Quit it before starting.", "\(pid)", "\(instanceId)")
        case .occupiedByUnknownProcess:
            return MizarStrings.text("Another process owns the socket at %@. Close it or use a separate socket path.", "\(controlSocketPath)")
        case .nonSocketPath:
            return MizarStrings.text("A file already exists at %@. Clear the socket path and try again.", "\(controlSocketPath)")
        }

        if let lockPath = lockFilePath, let holderPid = probeOccupiedLockFile(at: lockPath) {
            return MizarStrings.text("Another process holds the Mizar lock at %@ (PID %@). Quit it first.", "\(lockPath)", "\(holderPid)")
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
            return MizarStrings.text("Another Mizar instance owns the socket or lock (code %@). Quit it and try again.", "\(exitCode)")
        }

        for line in generationLogs.reversed() {
            if line.contains("Another instance of ") && line.contains("is already running") {
                return MizarStrings.text("Mizar is already running (%@). Quit the existing instance before continuing.", "\(line)")
            }
            if line.contains("Local control socket is already in use") {
                return MizarStrings.text("Another process owns the control socket. Quit it or use a separate socket path.")
            }
            if line.contains("Address already in use") || line.contains("address already in use") {
                return MizarStrings.text("Mizar’s port is in use (%@). Free the port or choose another in settings.", "\(line)")
            }
        }
        return nil
    }
}
