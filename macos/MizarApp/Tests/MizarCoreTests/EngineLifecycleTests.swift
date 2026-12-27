import Combine
import Darwin
import Foundation
import XCTest
@testable import MizarCore

private final class FakeCoreProcess: ManagedCoreProcess, @unchecked Sendable {
    let processIdentifier: Int32
    let generation: UInt64
    let instanceId: String
    let environment: [String: String]

    private let lock = NSLock()
    private var _isRunning = true
    private var _terminated = false
    private var _forceKilled = false
    private let onOutput: @Sendable (String) -> Void
    private let onExit: @Sendable (Int32, CoreTerminationReason) -> Void

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRunning
    }

    var wasTerminated: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _terminated
    }

    var wasForceKilled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _forceKilled
    }

    init(
        pid: Int32,
        request: CoreLaunchRequest,
        onOutput: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32, CoreTerminationReason) -> Void
    ) {
        self.processIdentifier = pid
        self.generation = request.generation
        self.instanceId = request.instanceId
        self.environment = request.environment
        self.onOutput = onOutput
        self.onExit = onExit
    }

    func emitOutput(_ text: String) {
        onOutput(text)
    }

    func simulateExit(code: Int32, reason: CoreTerminationReason = .exit) {
        lock.lock()
        guard _isRunning else {
            lock.unlock()
            return
        }
        _isRunning = false
        lock.unlock()
        onExit(code, reason)
    }

    func terminate() {
        lock.lock()
        _terminated = true
        lock.unlock()
        simulateExit(code: CoreExitCode.cleanShutdown, reason: .exit)
    }

    func forceKill() {
        lock.lock()
        _forceKilled = true
        lock.unlock()
        simulateExit(code: SIGKILL, reason: .uncaughtSignal)
    }
}

private final class MockControlTransport: ControlTransport, @unchecked Sendable {
    private let lock = NSLock()
    var statusHandler: (() throws -> EngineStatusPayload)?
    var restartHandler: (() throws -> RestartResult)?
    var shutdownHandler: (() throws -> ShutdownResult)?
    var socketProbeStatus: SocketOccupationStatus = .available

    private(set) var restartCallCount = 0
    private(set) var shutdownCallCount = 0

    func fetchStatus() throws -> EngineStatusPayload {
        lock.lock()
        let handler = statusHandler
        lock.unlock()
        guard let handler else {
            throw ControlSocketError.connectFailed(ECONNREFUSED)
        }
        return try handler()
    }

    func pairWithPin(_ pin: String, name: String) throws -> PinResult {
        PinResult(paired: true)
    }

    func setupInitialCredentials(username: String, password: String) throws -> CredentialsSetupResult {
        CredentialsSetupResult(credentialsConfigured: true)
    }

    func disconnectAll() throws -> DisconnectResult {
        DisconnectResult(disconnected: 0)
    }

    func unpair(uuid: String) throws -> UnpairResult {
        UnpairResult(unpaired: true)
    }

    func requestRestart() throws -> RestartResult {
        lock.lock()
        restartCallCount += 1
        let handler = restartHandler
        lock.unlock()
        if let handler {
            return try handler()
        }
        return RestartResult(restarting: true, instanceId: "mock", pid: 1, generation: 1)
    }

    func requestShutdown() throws -> ShutdownResult {
        lock.lock()
        shutdownCallCount += 1
        let handler = shutdownHandler
        lock.unlock()
        if let handler {
            return try handler()
        }
        return ShutdownResult(shuttingDown: true, instanceId: "mock", pid: 1, generation: 1)
    }

    func probeSocketOccupation() -> SocketOccupationStatus {
        lock.lock()
        defer { lock.unlock() }
        return socketProbeStatus
    }
}

@MainActor
final class EngineLifecycleTests: XCTestCase {
    private func assertEventually(
        timeout: TimeInterval = 3.0,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @MainActor () -> Bool
    ) async {
        let passed = await waitUntil(timeout: timeout, condition: condition)
        XCTAssertTrue(passed, message, file: file, line: line)
    }

    private func waitUntil(
        timeout: TimeInterval = 3.0,
        pollIntervalNs: UInt64 = 15_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollIntervalNs)
        }
        return condition()
    }

    private func makeStatus(
        proc: FakeCoreProcess,
        hostName: String = "TestMac",
        webPort: Int = 47990,
        readiness: CoreReadiness = .ready,
        httpReady: Bool = true,
        localAuthTokenReady: Bool = true,
        activeSessions: Int = 0,
        tokenPath: String? = nil
    ) -> EngineStatusPayload {
        EngineStatusPayload(
            instanceId: proc.instanceId,
            pid: proc.processIdentifier,
            generation: proc.generation,
            version: "0.3.0",
            hostName: hostName,
            webPort: webPort,
            readiness: readiness,
            httpReady: httpReady,
            localAuthTokenReady: localAuthTokenReady,
            localAuthTokenPath: tokenPath ?? "/tmp/mock-token-\(proc.generation)",
            credentialsConfigured: true,
            screenCaptureAllowed: true,
            activeSessions: activeSessions,
            runningAppId: 0,
            sessions: [],
            pairedClients: []
        )
    }

    private func makeHarness(
        backoffPolicy: RestartBackoffPolicy = RestartBackoffPolicy(maxRapidRestarts: 3, resetWindowSeconds: 60, baseDelaySeconds: 0.05),
        healthPolicy: EngineHealthPolicy = EngineHealthPolicy(
            startupGraceSeconds: 2.0,
            startingPollInterval: 60.0,
            steadyPollInterval: 60.0,
            unresponsiveFailureThreshold: 3,
            gracefulStopTimeoutSeconds: 1.0
        ),
        tokenLoader: @escaping (String) throws -> String = { "0123456789abcdef0123456789abcdef-\($0)" }
    ) -> (EngineController, MockControlTransport, () -> [FakeCoreProcess]) {
        let transport = MockControlTransport()
        var launched: [FakeCoreProcess] = []
        var nextPid: Int32 = 10_000

        let controller = EngineController(
            controlSocketPath: "/tmp/mizar-unit-\(UUID().uuidString)/control.sock",
            transport: transport,
            processLauncher: { request, onOutput, onExit in
                nextPid += 1
                let proc = FakeCoreProcess(pid: nextPid, request: request, onOutput: onOutput, onExit: onExit)
                launched.append(proc)
                return proc
            },
            coreBinaryResolver: { URL(fileURLWithPath: "/usr/bin/true") },
            tokenLoader: tokenLoader,
            backoffPolicy: backoffPolicy,
            healthPolicy: healthPolicy,
            refreshEnvironment: false
        )

        return (controller, transport, { launched })
    }

    // MARK: - Task 03: >= 4 Consecutive Restarts Within 60s Without Crash Backoff

    func testConsecutiveRestartsViaNativeIPCAndHTTPDoNotTriggerCrashBackoff() async {
        let (engine, transport, getLaunched) = makeHarness()

        transport.statusHandler = {
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            return self.makeStatus(proc: proc)
        }
        transport.restartHandler = {
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            proc.simulateExit(code: CoreExitCode.restartRequested)
            return RestartResult(
                restarting: true,
                instanceId: proc.instanceId,
                pid: proc.processIdentifier,
                generation: proc.generation
            )
        }

        engine.start()
        let booted = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 1 }
        XCTAssertTrue(booted)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)

        // Verify host shell injects generation, instanceId, host PID, and managed flag.
        let firstProc = try! XCTUnwrap(getLaunched().first)
        XCTAssertEqual(firstProc.environment["MIZAR_HOST_MANAGED"], "1")
        XCTAssertEqual(firstProc.environment["MIZAR_HOST_PID"], String(getpid()))
        XCTAssertEqual(firstProc.environment["MIZAR_CORE_GENERATION"], "1")
        XCTAssertEqual(firstProc.environment["MIZAR_INSTANCE_ID"], firstProc.instanceId)

        // 1. Native UI restart -> sends IPC restart, exits 85, relaunches gen 2.
        engine.restart()
        let gen2Ready = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 2 }
        XCTAssertTrue(gen2Ready)
        XCTAssertEqual(transport.restartCallCount, 1)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)

        // 2. Direct IPC cmd=restart semantics (core exits 85 without native restart() call) -> relaunches gen 3.
        getLaunched().last?.simulateExit(code: CoreExitCode.restartRequested)
        let gen3Ready = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 3 }
        XCTAssertTrue(gen3Ready)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)

        // 3. HTTP POST /api/restart semantics (platf::restart() exits 85) -> relaunches gen 4.
        getLaunched().last?.simulateExit(code: CoreExitCode.restartRequested)
        let gen4Ready = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 4 }
        XCTAssertTrue(gen4Ready)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)

        // 4. Native restart #2 -> relaunches gen 5 (4th restart within < 1s!).
        engine.restart()
        let gen5Ready = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 5 }
        XCTAssertTrue(gen5Ready)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)

        // 5. HTTP/IPC restart #3 -> relaunches gen 6 (5th restart within < 1s!).
        getLaunched().last?.simulateExit(code: CoreExitCode.restartRequested)
        let gen6Ready = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 6 }
        XCTAssertTrue(gen6Ready)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)
        XCTAssertEqual(getLaunched().count, 6)
        XCTAssertNil(engine.lastError)

        engine.stop()
    }

    func testHungEncoderRestartsTheEngineAndSaysWhy() async {
        let (engine, transport, getLaunched) = makeHarness()
        transport.statusHandler = {
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            return self.makeStatus(proc: proc)
        }
        engine.start()
        let booted = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 1 }
        XCTAssertTrue(booted)

        getLaunched().last?.simulateExit(code: CoreExitCode.encoderHung)
        let explained = await waitUntil { engine.lastError?.contains("video encoder") == true }
        XCTAssertTrue(explained, "\(engine.lastError ?? "no message")")
        let recovered = await waitUntil { engine.lifecycle == .running && engine.currentGeneration == 2 }
        XCTAssertTrue(recovered)
        engine.stop()
    }

    // MARK: - Task 03: Clean Stop & Shutdown Never Auto-Restart

    func testCleanStopAndCoreShutdownNeverAutoRestart() async {
        let (engine, transport, getLaunched) = makeHarness()

        transport.statusHandler = {
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            return self.makeStatus(proc: proc)
        }
        transport.shutdownHandler = {
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            proc.simulateExit(code: CoreExitCode.cleanShutdown)
            return ShutdownResult(
                shuttingDown: true,
                instanceId: proc.instanceId,
                pid: proc.processIdentifier,
                generation: proc.generation
            )
        }

        // Case A: Native stop() sends IPC shutdown and stays stopped forever.
        engine.start()
        await assertEventually { engine.lifecycle == .running }
        engine.stop()
        await assertEventually { engine.lifecycle == .stopped }
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(engine.lifecycle, .stopped)
        XCTAssertEqual(getLaunched().count, 1)
        XCTAssertEqual(transport.shutdownCallCount, 1)

        // Case B: Core-initiated clean shutdown (IPC cmd=shutdown or HTTP /api/shutdown -> exit 0) stays stopped.
        engine.start()
        await assertEventually { engine.lifecycle == .running && engine.currentGeneration == 2 }
        getLaunched().last?.simulateExit(code: CoreExitCode.cleanShutdown)
        await assertEventually { engine.lifecycle == .stopped }
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(engine.lifecycle, .stopped)
        XCTAssertEqual(getLaunched().count, 2)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)
    }

    // MARK: - Task 03: Consecutive Crash Rate-Limiting & Stale Delayed Restart Cancellation

    func testRecoveryNoticeOnlyAfterAutomaticRestartReachesReady() async {
        let policy = RestartBackoffPolicy(maxRapidRestarts: 3, resetWindowSeconds: 60, baseDelaySeconds: 0.04)
        let (engine, transport, launched) = makeHarness(backoffPolicy: policy)
        var notices = [HostNotice]()
        engine.onHostNotice = { notices.append($0) }
        transport.statusHandler = {
            guard let proc = launched().last else { throw ControlSocketError.connectFailed(ECONNREFUSED) }
            return self.makeStatus(proc: proc)
        }
        engine.start()
        await assertEventually { engine.lifecycle == .running }
        XCTAssertTrue(notices.isEmpty)
        launched().last?.simulateExit(code: 1)
        await assertEventually { engine.lifecycle == .running && engine.currentGeneration == 2 }
        XCTAssertEqual(notices, [.recovered])
        launched().last?.simulateExit(code: CoreExitCode.restartRequested)
        await assertEventually { engine.lifecycle == .running && engine.currentGeneration == 3 }
        XCTAssertEqual(notices, [.recovered])
        engine.stop()
    }

    func testConsecutiveCrashRateLimitingAndCancelledDelayedRestart() async {
        let fastBackoff = RestartBackoffPolicy(maxRapidRestarts: 3, resetWindowSeconds: 60, baseDelaySeconds: 0.04)
        let (engine, transport, getLaunched) = makeHarness(backoffPolicy: fastBackoff)

        transport.statusHandler = {
            throw ControlSocketError.connectFailed(ECONNREFUSED)
        }

        engine.start()
        XCTAssertEqual(getLaunched().count, 1)

        // Crash 1 -> schedules backoff attempt 1 -> auto-restarts gen 2
        getLaunched().last?.simulateExit(code: 1)
        await assertEventually { getLaunched().count == 2 && engine.crashBackoffAttempts == 1 }

        // Crash 2 -> schedules backoff attempt 2 -> auto-restarts gen 3
        getLaunched().last?.simulateExit(code: SIGSEGV, reason: .uncaughtSignal)
        await assertEventually { getLaunched().count == 3 && engine.crashBackoffAttempts == 2 }

        // Crash 3 -> schedules backoff attempt 3 -> auto-restarts gen 4
        getLaunched().last?.simulateExit(code: 2)
        await assertEventually { getLaunched().count == 4 && engine.crashBackoffAttempts == 3 }

        // Crash 4 -> exceeds maxRapidRestarts (3) -> enters .error and NEVER auto-restarts!
        getLaunched().last?.simulateExit(code: 1)
        let enteredError = await waitUntil {
            if case .error = engine.lifecycle { return true }
            return false
        }
        XCTAssertTrue(enteredError)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(getLaunched().count, 4)

        // Now verify stale delayed crash-restart task is cancelled by stop().
        let slowBackoff = RestartBackoffPolicy(maxRapidRestarts: 3, resetWindowSeconds: 60, baseDelaySeconds: 0.25)
        let (engine2, _, getLaunched2) = makeHarness(backoffPolicy: slowBackoff)
        engine2.start()
        XCTAssertEqual(getLaunched2().count, 1)
        getLaunched2().last?.simulateExit(code: 1)
        await assertEventually { engine2.crashBackoffAttempts == 1 }

        // User clicks stop() while delayed restart is pending!
        engine2.stop()
        XCTAssertEqual(engine2.lifecycle, .stopped)
        try? await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(getLaunched2().count, 1, "Stale delayed restart task must be cancelled on stop()")
        XCTAssertEqual(engine2.lifecycle, .stopped)
    }

    // MARK: - Task 04: Delayed Readiness, HTTP Not Ready, IPC Timeout & Recovery

    func testDelayedReadinessHttpNotReadyIpcTimeoutAndRecovery() async {
        let policy = EngineHealthPolicy(
            startupGraceSeconds: 1.0,
            startingPollInterval: 60.0,
            steadyPollInterval: 60.0,
            unresponsiveFailureThreshold: 3,
            gracefulStopTimeoutSeconds: 1.0
        )
        let (engine, transport, getLaunched) = makeHarness(healthPolicy: policy)

        // Phase 1: Delayed IPC readiness during startup grace stays .starting, but records failure (not silently ignored).
        transport.statusHandler = {
            throw ControlSocketError.connectFailed(ECONNREFUSED)
        }
        engine.start()
        await assertEventually { engine.consecutivePollFailures == 1 && engine.lastPollError != nil }
        XCTAssertEqual(engine.lifecycle, .starting)

        // Phase 2: IPC connects, but HTTP is not ready yet during startup grace -> stays .starting.
        transport.statusHandler = {
            let proc = getLaunched().last!
            return self.makeStatus(proc: proc, readiness: .starting, httpReady: false, localAuthTokenReady: false)
        }
        engine.pollNow()
        await assertEventually { engine.status != nil && engine.consecutivePollFailures == 0 }
        XCTAssertEqual(engine.lifecycle, .starting)

        // Phase 3: the grace period runs out while HTTP is still not ready. Nothing else arrives, yet it turns .degraded.
        let becameDegradedForHttp = await waitUntil {
            if case .degraded(let msg) = engine.lifecycle {
                return msg.contains("HTTPS")
            }
            return false
        }
        XCTAssertTrue(becameDegradedForHttp)
        XCTAssertNotNil(engine.lastError)

        // Phase 4: HTTP & token become ready -> recovers to .running!
        transport.statusHandler = {
            let proc = getLaunched().last!
            return self.makeStatus(proc: proc, readiness: .ready, httpReady: true, localAuthTokenReady: true)
        }
        engine.pollNow()
        await assertEventually { engine.lifecycle == .running }
        XCTAssertNil(engine.lastError)
        XCTAssertEqual(engine.consecutivePollFailures, 0)

        // Phase 5: IPC timeouts (1/3 -> .degraded, 2/3 -> .degraded, 3/3 -> .unresponsive).
        transport.statusHandler = {
            throw ControlSocketError.receiveFailed(EAGAIN)
        }
        engine.pollNow()
        await assertEventually { engine.consecutivePollFailures == 1 }
        if case .degraded = engine.lifecycle {} else {
            XCTFail("Expected .degraded after 1st timeout, got \(engine.lifecycle)")
        }

        engine.pollNow()
        await assertEventually { engine.consecutivePollFailures == 2 }
        if case .degraded = engine.lifecycle {} else {
            XCTFail("Expected .degraded after 2nd timeout, got \(engine.lifecycle)")
        }

        engine.pollNow()
        await assertEventually { engine.consecutivePollFailures == 3 }
        if case .unresponsive = engine.lifecycle {} else {
            XCTFail("Expected .unresponsive after 3rd timeout, got \(engine.lifecycle)")
        }

        // Phase 6: IPC recovers -> transitions cleanly back to .running!
        transport.statusHandler = {
            let proc = getLaunched().last!
            return self.makeStatus(proc: proc, readiness: .ready, httpReady: true, localAuthTokenReady: true)
        }
        engine.pollNow()
        await assertEventually { engine.lifecycle == .running }
        XCTAssertEqual(engine.consecutivePollFailures, 0)
        XCTAssertNil(engine.lastError)
        XCTAssertNil(engine.lastPollError)

        engine.stop()
    }

    // MARK: - Task 04: Stale Late Response From Previous Generation Is Strictly Ignored

    func testStaleLateResponseFromPreviousGenerationCannotOverwriteNewInstanceState() async {
        let (engine, transport, getLaunched) = makeHarness()

        let gen1PollStarted = DispatchSemaphore(value: 0)
        let releaseGen1Poll = DispatchSemaphore(value: 0)
        let stateLock = NSLock()
        var blockNextPoll = false
        var staleGen1Payload: EngineStatusPayload?

        transport.statusHandler = {
            stateLock.lock()
            let shouldBlock = blockNextPoll
            if shouldBlock {
                blockNextPoll = false
            }
            stateLock.unlock()

            if shouldBlock {
                gen1PollStarted.signal()
                _ = releaseGen1Poll.wait(timeout: .now() + 5.0)
                return staleGen1Payload!
            }
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            return self.makeStatus(proc: proc, hostName: "Host-Gen-\(proc.generation)", activeSessions: 0)
        }
        transport.restartHandler = {
            let proc = getLaunched().last!
            proc.simulateExit(code: CoreExitCode.restartRequested)
            return RestartResult(
                restarting: true,
                instanceId: proc.instanceId,
                pid: proc.processIdentifier,
                generation: proc.generation
            )
        }

        engine.start()
        await assertEventually { engine.lifecycle == .running && engine.status?.hostName == "Host-Gen-1" }

        let gen1Proc = getLaunched().first!
        staleGen1Payload = makeStatus(proc: gen1Proc, hostName: "STALE-GEN-1", activeSessions: 9)

        // Start a poll for gen 1 that hangs in flight.
        stateLock.withLock {
            blockNextPoll = true
        }
        engine.pollNow()
        XCTAssertEqual(gen1PollStarted.wait(timeout: .now() + 2.0), .success)

        // While gen 1's poll is STILL in flight, restart into gen 2!
        engine.restart()
        await assertEventually { engine.lifecycle == .running && engine.currentGeneration == 2 && engine.status?.hostName == "Host-Gen-2" }

        // Now release gen 1's stale late response!
        releaseGen1Poll.signal()
        try? await Task.sleep(nanoseconds: 150_000_000)

        // Gen 2 state must remain completely untouched.
        XCTAssertEqual(engine.currentGeneration, 2)
        XCTAssertEqual(engine.status?.hostName, "Host-Gen-2")
        XCTAssertEqual(engine.status?.activeSessions, 0)
        XCTAssertEqual(engine.lifecycle, .running)

        // Also verify a mismatched instanceId/PID payload on the current generation is rejected (not applied).
        let foreignProc = FakeCoreProcess(
            pid: 99_999,
            request: CoreLaunchRequest(
                executableURL: URL(fileURLWithPath: "/usr/bin/true"),
                environment: [:],
                generation: 2,
                instanceId: "foreign-instance"
            ),
            onOutput: { _ in },
            onExit: { _, _ in }
        )
        transport.statusHandler = {
            self.makeStatus(proc: foreignProc, hostName: "FOREIGN-HOST", activeSessions: 5)
        }
        engine.pollNow()
        let flaggedMismatch = await waitUntil {
            if case .degraded(let msg) = engine.lifecycle {
                return msg.contains("99999")
            }
            return false
        }
        XCTAssertTrue(flaggedMismatch)
        XCTAssertEqual(engine.status?.hostName, "Host-Gen-2", "Foreign status payload must never overwrite current status")

        engine.stop()
    }

    // MARK: - Task 12: Cross-Layer Token Rotation & Host Events Across Restart

    func testRestartRotatesLocalTokenAndEmitsHostEventsWithoutLeakingSecret() async {
        let (engine, transport, getLaunched) = makeHarness()
        var recordedEvents: [MizarHostEvent] = []
        let cancellable = engine.hostEvents.sink { event in
            recordedEvents.append(event)
        }
        defer { cancellable.cancel() }

        transport.statusHandler = {
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            return self.makeStatus(proc: proc)
        }
        transport.restartHandler = {
            guard let proc = getLaunched().last else {
                throw ControlSocketError.connectFailed(ECONNREFUSED)
            }
            proc.simulateExit(code: CoreExitCode.restartRequested)
            return RestartResult(
                restarting: true,
                instanceId: proc.instanceId,
                pid: proc.processIdentifier,
                generation: proc.generation
            )
        }

        engine.start()
        await assertEventually { engine.lifecycle == .running && engine.tokenReady && engine.tokenGeneration == 1 }
        let gen1Token = try! XCTUnwrap(engine.currentLocalAuthToken)
        XCTAssertTrue(gen1Token.contains("/tmp/mock-token-1"))

        engine.restart()
        await assertEventually { engine.lifecycle == .running && engine.currentGeneration == 2 && engine.tokenGeneration == 2 }
        let gen2Token = try! XCTUnwrap(engine.currentLocalAuthToken)
        XCTAssertTrue(gen2Token.contains("/tmp/mock-token-2"))
        XCTAssertNotEqual(gen1Token, gen2Token)

        // Verify lifecycleChanged and tokenRotated events were emitted for both generations.
        let tokenEvents = recordedEvents.filter { $0.type == "tokenRotated" }
        XCTAssertEqual(tokenEvents.count, 2)
        XCTAssertEqual(tokenEvents.last?.data["generation"] as? Int, 2)
        XCTAssertEqual(tokenEvents.last?.data["coreGeneration"] as? UInt64, 2)
        XCTAssertEqual(tokenEvents.last?.data["webPort"] as? Int, 47990)

        let lifecycleEvents = recordedEvents.filter { $0.type == "lifecycleChanged" }
        XCTAssertTrue(lifecycleEvents.contains { ($0.data["lifecycle"] as? String) == "running" && ($0.data["generation"] as? UInt64) == 2 })

        // Verify neither secret token ever appears in any emitted event JSON or recentLogs.
        for event in recordedEvents {
            let serialized = MizarBridgeScriptBuilder.jsJSONLiteral(event.data)
            XCTAssertFalse(serialized.contains(gen1Token), "gen1 secret leaked in event \(event.type)")
            XCTAssertFalse(serialized.contains(gen2Token), "gen2 secret leaked in event \(event.type)")
        }
        for line in engine.recentLogs {
            XCTAssertFalse(line.contains(gen1Token), "gen1 secret leaked in logs")
            XCTAssertFalse(line.contains(gen2Token), "gen2 secret leaked in logs")
        }

        // Stopping clears local auth token immediately.
        engine.stop()
        await assertEventually { engine.lifecycle == .stopped }
        XCTAssertFalse(engine.tokenReady)
        XCTAssertNil(engine.currentLocalAuthToken)
    }

    // MARK: - Console page survives control-channel drops

    func testConsolePageSurvivesDropsAndReloadsOnlyForANewPortOrToken() async {
        let (engine, transport, getLaunched) = makeHarness()
        var target: ConsolePageTarget?
        var webPort = 47990
        func follow() -> ConsolePageTarget? {
            target = ConsolePageTarget.next(
                current: target,
                lifecycle: engine.lifecycle,
                tokenReady: engine.tokenReady,
                webPort: engine.webPort,
                tokenGeneration: engine.tokenGeneration
            )
            return target
        }
        func surface() -> ConsoleSurface { .resolve(lifecycle: engine.lifecycle, pageLoaded: true) }
        let healthy: () throws -> EngineStatusPayload = { self.makeStatus(proc: getLaunched().last!, webPort: webPort) }

        XCTAssertNil(follow(), "No page exists before the core is ready")
        transport.statusHandler = healthy
        engine.start()
        await assertEventually { engine.lifecycle == .running }
        let first = follow()
        XCTAssertEqual(first, ConsolePageTarget(webPort: 47990, tokenGeneration: 1))
        XCTAssertEqual(surface(), .page)

        // Two failures in a row stay below the threshold: the page keeps its target and only gets a notice.
        transport.statusHandler = { throw ControlSocketError.receiveFailed(EAGAIN) }
        for failures in 1...2 {
            engine.pollNow()
            await assertEventually { engine.consecutivePollFailures == failures }
            guard case .pageWithNotice = surface() else {
                return XCTFail("Expected a notice after \(failures) failures, got \(surface())")
            }
            XCTAssertEqual(follow(), first)
        }

        // The third one covers the page but still does not replace it.
        engine.pollNow()
        await assertEventually { engine.consecutivePollFailures == 3 }
        XCTAssertEqual(surface(), .fallback)
        XCTAssertEqual(follow(), first)

        transport.statusHandler = healthy
        engine.pollNow()
        await assertEventually { engine.lifecycle == .running }
        XCTAssertEqual(surface(), .page)
        XCTAssertEqual(follow(), first)

        webPort = 48990
        engine.pollNow()
        await assertEventually { engine.webPort == 48990 }
        XCTAssertEqual(follow(), ConsolePageTarget(webPort: 48990, tokenGeneration: 1))

        // The core is gone and reports no port. The page must not chase the default one.
        getLaunched().last?.simulateExit(code: CoreExitCode.cleanShutdown)
        await assertEventually { engine.lifecycle == .stopped }
        XCTAssertEqual(engine.webPort, MizarDefaults.defaultWebPort)
        XCTAssertEqual(follow(), ConsolePageTarget(webPort: 48990, tokenGeneration: 1))
        XCTAssertEqual(surface(), .fallback)

        // The next core writes a new token, which is the other reason to load a new page.
        engine.start()
        await assertEventually { engine.lifecycle == .running }
        XCTAssertEqual(follow(), ConsolePageTarget(webPort: 48990, tokenGeneration: 2))
        engine.stop()
    }

    func testReadingTheSameTokenAgainIsNotARotation() async {
        var tokenFails = false
        var tokenPath = "/tmp/a"
        let (engine, transport, getLaunched) = makeHarness(tokenLoader: { _ in
            if tokenFails { throw ControlSocketError.receiveFailed(EIO) }
            return "0123456789abcdef0123456789abcdef"
        })
        var rotations = 0
        let cancellable = engine.hostEvents.sink { if $0.type == "tokenRotated" { rotations += 1 } }
        defer { cancellable.cancel() }

        transport.statusHandler = { self.makeStatus(proc: getLaunched().last!, tokenPath: tokenPath) }
        engine.start()
        await assertEventually { engine.lifecycle == .running }
        XCTAssertEqual(engine.tokenGeneration, 1)

        // A new path forces another read, and that read fails once.
        tokenFails = true
        tokenPath = "/tmp/b"
        engine.pollNow()
        await assertEventually { !engine.tokenReady }
        XCTAssertNil(engine.currentLocalAuthToken)

        tokenFails = false
        engine.pollNow()
        await assertEventually { engine.lifecycle == .running && engine.tokenReady }
        XCTAssertNotNil(engine.currentLocalAuthToken)
        XCTAssertEqual(engine.tokenGeneration, 1)
        XCTAssertEqual(rotations, 1)
        engine.stop()
    }

    func testStartupErrorsAreActionableAndDoNotRetry() async {
        for (code, hint) in [(CoreExitCode.missingAsset, "apps.json"), (CoreExitCode.invalidConfig, "mizar.conf")] {
            let (engine, _, launched) = makeHarness()
            engine.start()
            launched().last?.simulateExit(code: code)
            let failed = await waitUntil {
                if case .error(let message) = engine.lifecycle { return message.contains(hint) }
                return false
            }
            XCTAssertTrue(failed)
            XCTAssertEqual(engine.crashBackoffAttempts, 0)
            XCTAssertEqual(launched().count, 1)
        }
    }

    // MARK: - Task 04: Socket, Lock & Port Occupation Conflicts (No Crash Loop, No pkill)

    func testSocketAndPortConflictSurfaceActionableErrorsWithoutCrashLoop() async {
        let (engine, transport, getLaunched) = makeHarness()

        // 1. Pre-flight occupied socket prevents launching and surfaces PID/instanceId cleanly.
        transport.socketProbeStatus = .occupiedByLiveCore(pid: 55123, instanceId: "existing-core-1")
        engine.start()
        if case .error(let msg) = engine.lifecycle {
            XCTAssertTrue(msg.contains("55123"))
            XCTAssertTrue(msg.contains("existing-core-1"))
        } else {
            XCTFail("Expected .error on occupied socket, got \(engine.lifecycle)")
        }
        XCTAssertEqual(getLaunched().count, 0)

        // 2. Port conflict reported via core logs + non-zero exit must NOT crash-loop auto-restart.
        transport.socketProbeStatus = .available
        engine.start()
        XCTAssertEqual(getLaunched().count, 1)
        getLaunched().last?.emitOutput("Fatal: Couldn't start Configuration HTTPS server on port [47990]: Address already in use\n")
        try? await Task.sleep(nanoseconds: 50_000_000)
        getLaunched().last?.simulateExit(code: 1)

        let enteredPortError = await waitUntil {
            if case .error(let msg) = engine.lifecycle {
                return msg.contains("47990")
            }
            return false
        }
        XCTAssertTrue(enteredPortError)
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(getLaunched().count, 1, "Port conflict must not trigger crash-loop retries")
        XCTAssertEqual(engine.crashBackoffAttempts, 0)

        // 3. Exit code 86 (instance conflict) must NOT crash-loop auto-restart.
        engine.start()
        XCTAssertEqual(getLaunched().count, 2)
        getLaunched().last?.simulateExit(code: CoreExitCode.instanceConflict)
        let enteredLockError = await waitUntil {
            if case .error(let msg) = engine.lifecycle {
                return msg.contains("86")
            }
            return false
        }
        XCTAssertTrue(enteredLockError)
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(getLaunched().count, 2)
        XCTAssertEqual(engine.crashBackoffAttempts, 0)
    }

    // MARK: - Task 03 & 04: Real Controlled Subprocess Tests (Zero Orphans & Parent Exit)

    func testRealControlledSubprocessStopAppExitAndParentDeathLeaveNoOrphans() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("mz-proc-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tokenFile = tempDir.appendingPathComponent("local-auth.token")
        let tokenVal = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
        try Data((tokenVal + "\n").utf8).write(to: tokenFile)
        XCTAssertEqual(chmod(tokenFile.path, 0o600), 0)

        let childPidFile = tempDir.appendingPathComponent("helper.pid")
        let sockPath = tempDir.appendingPathComponent("control.sock").path
        let mockScript = tempDir.appendingPathComponent("mock-core.py")

        let scriptBody = """
        #!/usr/bin/env python3
        import json, os, select, signal, socket, subprocess, sys, time

        sock_path = os.environ["MIZAR_CONTROL_SOCKET"]
        instance_id = os.environ.get("MIZAR_INSTANCE_ID", f"py-{os.getpid()}")
        generation = int(os.environ.get("MIZAR_CORE_GENERATION", "0"))
        host_pid = int(os.environ.get("MIZAR_HOST_PID", "0"))
        token_path = os.environ["TEST_TOKEN_FILE"]
        child_pid_file = os.environ["TEST_CHILD_PID_FILE"]

        helper = subprocess.Popen(["/bin/sleep", "60"])
        with open(child_pid_file, "w") as f:
            f.write(str(helper.pid))

        stop_code = None

        def handle_term(signum, frame):
            global stop_code
            if stop_code is None:
                stop_code = 0

        signal.signal(signal.SIGTERM, handle_term)
        signal.signal(signal.SIGINT, handle_term)

        if os.path.exists(sock_path):
            os.unlink(sock_path)
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(sock_path)
        os.chmod(sock_path, 0o600)
        srv.listen(8)
        srv.setblocking(False)

        try:
            while stop_code is None:
                if host_pid > 1:
                    try:
                        os.kill(host_pid, 0)
                    except ProcessLookupError:
                        stop_code = 0
                        break
                r, _, _ = select.select([srv], [], [], 0.05)
                if not r:
                    continue
                conn, _ = srv.accept()
                conn.setblocking(True)
                conn.settimeout(2.0)
                try:
                    raw = conn.recv(4096).decode("utf-8").strip()
                    req = json.loads(raw)
                    cmd = req.get("cmd")
                    if cmd == "status":
                        reply = {
                            "ok": True,
                            "data": {
                                "instanceId": instance_id,
                                "pid": os.getpid(),
                                "generation": generation,
                                "version": "0.3.0",
                                "hostName": "RealMockMac",
                                "webPort": 47990,
                                "readiness": "ready",
                                "httpReady": True,
                                "localAuthTokenReady": True,
                                "localAuthTokenPath": token_path,
                                "credentialsConfigured": True,
                                "remoteAccessEnabled": True,
                                "screenCaptureAllowed": True,
                                "activeSessions": 0,
                                "runningAppId": 0,
                                "sessions": [],
                                "pairedClients": []
                            }
                        }
                    elif cmd == "shutdown":
                        reply = {"ok": True, "data": {"shuttingDown": True, "instanceId": instance_id, "pid": os.getpid(), "generation": generation}}
                        stop_code = 0
                    elif cmd == "restart":
                        reply = {"ok": True, "data": {"restarting": True, "instanceId": instance_id, "pid": os.getpid(), "generation": generation}}
                        stop_code = 85
                    else:
                        reply = {"ok": False, "error": {"code": "unknown_command", "message": f"Unknown: {cmd}"}}
                    conn.sendall((json.dumps(reply) + "\\n").encode("utf-8"))
                finally:
                    conn.close()
        finally:
            srv.close()
            if os.path.exists(sock_path):
                try:
                    os.unlink(sock_path)
                except OSError:
                    pass
            if helper.poll() is None:
                helper.terminate()
                try:
                    helper.wait(timeout=1.5)
                except subprocess.TimeoutExpired:
                    helper.kill()
                    helper.wait()

        sys.exit(stop_code if stop_code is not None else 0)
        """
        try Data(scriptBody.utf8).write(to: mockScript)
        XCTAssertEqual(chmod(mockScript.path, 0o755), 0)

        func processIsAlive(_ pid: Int32) -> Bool {
            if kill(pid, 0) == 0 { return true }
            return errno != ESRCH
        }

        // Subtest A: Clean stop() terminates real mock core + its spawned child helper (zero orphans).
        let engine = EngineController(
            controlSocketPath: sockPath,
            processLauncher: { request, onOutput, onExit in
                var env = request.environment
                env["TEST_TOKEN_FILE"] = tokenFile.path
                env["TEST_CHILD_PID_FILE"] = childPidFile.path
                let enriched = CoreLaunchRequest(
                    executableURL: request.executableURL,
                    environment: env,
                    generation: request.generation,
                    instanceId: request.instanceId
                )
                let proc = Process()
                proc.executableURL = enriched.executableURL
                proc.environment = enriched.environment
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty { handle.readabilityHandler = nil; return }
                    if let s = String(data: data, encoding: .utf8) { onOutput(s) }
                }
                proc.terminationHandler = { p in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    onExit(p.terminationStatus, p.terminationReason == .uncaughtSignal ? .uncaughtSignal : .exit)
                }
                try proc.run()
                return TestRealProcessBox(process: proc, pipe: pipe)
            },
            coreBinaryResolver: { mockScript },
            healthPolicy: EngineHealthPolicy(
                startupGraceSeconds: 5.0,
                startingPollInterval: 0.1,
                steadyPollInterval: 0.5,
                unresponsiveFailureThreshold: 3,
                gracefulStopTimeoutSeconds: 2.0
            ),
            refreshEnvironment: false
        )

        engine.start()
        await assertEventually(timeout: 4.0) { engine.lifecycle == .running && engine.tokenReady }
        let corePidA = try XCTUnwrap(engine.currentPid)
        let helperPidA = Int32(try String(contentsOf: childPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        XCTAssertTrue(processIsAlive(corePidA))
        XCTAssertTrue(processIsAlive(helperPidA))

        engine.stop()
        await assertEventually(timeout: 3.0) { engine.lifecycle == .stopped }
        await assertEventually(timeout: 2.0) { !processIsAlive(corePidA) && !processIsAlive(helperPidA) }

        // Subtest B: stopSynchronouslyForAppExit() terminates real mock core + its spawned child helper (zero orphans).
        engine.start()
        let gen2Booted = await waitUntil(timeout: 4.0) { engine.lifecycle == .running && engine.currentGeneration == 2 }
        XCTAssertTrue(
            gen2Booted,
            "gen2 failed to reach running: lifecycle=\(engine.lifecycle) gen=\(engine.currentGeneration) lastError=\(String(describing: engine.lastError)) logs=\(engine.recentLogs.suffix(10))"
        )
        let corePidB = try XCTUnwrap(engine.currentPid)
        let helperPidB = Int32(try String(contentsOf: childPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        XCTAssertTrue(processIsAlive(corePidB))
        XCTAssertTrue(processIsAlive(helperPidB))

        engine.stopSynchronouslyForAppExit()
        await assertEventually(timeout: 2.0) { !processIsAlive(corePidB) && !processIsAlive(helperPidB) }

        // Subtest C: Simulated unexpected host shell death (SIGKILL) triggers clean core + helper exit.
        let fakeHost = Process()
        fakeHost.executableURL = URL(fileURLWithPath: "/bin/sleep")
        fakeHost.arguments = ["60"]
        try fakeHost.run()

        let parentTestSock = tempDir.appendingPathComponent("parent-death.sock").path
        let parentHelperPidFile = tempDir.appendingPathComponent("parent-helper.pid")
        let orphanCore = Process()
        orphanCore.executableURL = mockScript
        var orphanEnv = ProcessInfo.processInfo.environment
        orphanEnv["MIZAR_CONTROL_SOCKET"] = parentTestSock
        orphanEnv["MIZAR_HOST_PID"] = String(fakeHost.processIdentifier)
        orphanEnv["MIZAR_CORE_GENERATION"] = "99"
        orphanEnv["MIZAR_INSTANCE_ID"] = "parent-death-test"
        orphanEnv["TEST_TOKEN_FILE"] = tokenFile.path
        orphanEnv["TEST_CHILD_PID_FILE"] = parentHelperPidFile.path
        orphanCore.environment = orphanEnv
        try orphanCore.run()

        defer {
            if fakeHost.isRunning { kill(fakeHost.processIdentifier, SIGKILL) }
            if orphanCore.isRunning { kill(orphanCore.processIdentifier, SIGKILL) }
        }

        let helperReady = await waitUntil(timeout: 3.0) {
            FileManager.default.fileExists(atPath: parentHelperPidFile.path)
        }
        XCTAssertTrue(helperReady)
        let orphanHelperPid = Int32(try String(contentsOf: parentHelperPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        XCTAssertTrue(processIsAlive(orphanCore.processIdentifier))
        XCTAssertTrue(processIsAlive(orphanHelperPid))

        // Kill fake host shell with SIGKILL and wait for it to be reaped.
        kill(fakeHost.processIdentifier, SIGKILL)
        fakeHost.waitUntilExit()

        let cleanedUp = await waitUntil(timeout: 3.0) {
            !orphanCore.isRunning && !processIsAlive(orphanHelperPid)
        }
        XCTAssertTrue(cleanedUp, "Core and its child helper must exit cleanly after host shell dies")
    }

    func testSupervisorTerminateRespectsUnifiedDeadlineBudget() {
        final class StubbornMockProcess: ManagedCoreProcess, @unchecked Sendable {
            private let lock = NSLock()
            private var _running = true
            private var _terminated = false
            private var _forceKilled = false

            var processIdentifier: Int32 { 7777 }
            var isRunning: Bool {
                lock.lock(); defer { lock.unlock() }
                return _running
            }
            var terminated: Bool {
                lock.lock(); defer { lock.unlock() }
                return _terminated
            }
            var forceKilled: Bool {
                lock.lock(); defer { lock.unlock() }
                return _forceKilled
            }

            func terminate() {
                lock.lock(); _terminated = true; lock.unlock()
                // Intentionally ignore SIGTERM to exercise SIGKILL escalation.
            }

            func forceKill() {
                lock.lock(); _forceKilled = true; _running = false; lock.unlock()
            }

            func exitCleanly() {
                lock.lock(); _running = false; lock.unlock()
            }
        }

        // Case 1: Slow IPC + stubborn process must still escalate to SIGKILL inside a single total budget.
        let stubborn = StubbornMockProcess()
        let slowClient = MockControlTransport()
        slowClient.shutdownHandler = {
            Thread.sleep(forTimeInterval: 0.08)
            return ShutdownResult(shuttingDown: true, instanceId: "stubborn", pid: 7777, generation: 1)
        }

        let start = Date()
        CoreProcessSupervisor.terminate(stubborn, client: slowClient, restart: false, timeout: 0.25)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(slowClient.shutdownCallCount, 1)
        XCTAssertTrue(stubborn.terminated, "Must attempt SIGTERM before SIGKILL")
        XCTAssertTrue(stubborn.forceKilled, "Must escalate to SIGKILL when deadline expires")
        XCTAssertFalse(stubborn.isRunning)
        XCTAssertLessThan(
            elapsed,
            0.42,
            "Unified deadline budget must not stack IPC grace + full SIGTERM timeout (elapsed=\(elapsed)s)"
        )

        // Case 2: Process exiting promptly on IPC shutdown skips SIGTERM and SIGKILL.
        let cleanProc = StubbornMockProcess()
        let fastClient = MockControlTransport()
        fastClient.shutdownHandler = {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) {
                cleanProc.exitCleanly()
            }
            return ShutdownResult(shuttingDown: true, instanceId: "clean", pid: 7777, generation: 2)
        }

        let cleanStart = Date()
        CoreProcessSupervisor.terminate(cleanProc, client: fastClient, restart: false, timeout: 1.0)
        let cleanElapsed = Date().timeIntervalSince(cleanStart)

        XCTAssertEqual(fastClient.shutdownCallCount, 1)
        XCTAssertFalse(cleanProc.terminated, "Clean IPC exit must not send SIGTERM")
        XCTAssertFalse(cleanProc.forceKilled, "Clean IPC exit must not send SIGKILL")
        XCTAssertLessThan(cleanElapsed, 0.35)

        // Case 3: Slow IPC consuming >40% of budget must not starve SIGTERM before SIGKILL.
        // The budget leaves a busy CI runner most of a second for the exit.
        final class GracefulSigtermProcess: ManagedCoreProcess, @unchecked Sendable {
            private let lock = NSLock()
            private var _running = true
            private var _terminated = false
            private var _forceKilled = false

            var processIdentifier: Int32 { 7778 }
            var isRunning: Bool {
                lock.lock(); defer { lock.unlock() }
                return _running
            }
            var terminated: Bool {
                lock.lock(); defer { lock.unlock() }
                return _terminated
            }
            var forceKilled: Bool {
                lock.lock(); defer { lock.unlock() }
                return _forceKilled
            }

            func terminate() {
                lock.lock(); _terminated = true; lock.unlock()
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.04) {
                    self.lock.lock()
                    self._running = false
                    self.lock.unlock()
                }
            }

            func forceKill() {
                lock.lock(); _forceKilled = true; _running = false; lock.unlock()
            }
        }

        let gracefulProc = GracefulSigtermProcess()
        let verySlowIpc = MockControlTransport()
        verySlowIpc.shutdownHandler = {
            Thread.sleep(forTimeInterval: 0.65)
            return ShutdownResult(shuttingDown: true, instanceId: "slow-ipc", pid: 7778, generation: 3)
        }

        let slowIpcStart = Date()
        CoreProcessSupervisor.terminate(gracefulProc, client: verySlowIpc, restart: false, timeout: 1.5)
        let slowIpcElapsed = Date().timeIntervalSince(slowIpcStart)

        XCTAssertTrue(gracefulProc.terminated, "Slow IPC must escalate to SIGTERM once IPC slice elapsed")
        XCTAssertFalse(gracefulProc.forceKilled, "Slow IPC must preserve remaining budget for graceful SIGTERM exit")
        XCTAssertLessThan(slowIpcElapsed, 1.55)
    }
}

private final class TestRealProcessBox: ManagedCoreProcess, @unchecked Sendable {
    private let process: Process
    private let pipe: Pipe

    init(process: Process, pipe: Pipe) {
        self.process = process
        self.pipe = pipe
    }

    var processIdentifier: Int32 { process.processIdentifier }
    var isRunning: Bool { process.isRunning }
    func terminate() { if process.isRunning { process.terminate() } }
    func forceKill() { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }

    deinit {
        pipe.fileHandleForReading.readabilityHandler = nil
    }
}
