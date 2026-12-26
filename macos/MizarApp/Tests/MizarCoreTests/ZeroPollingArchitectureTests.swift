import AppKit
import Combine
import Darwin
import Foundation
import XCTest
@testable import MizarCore

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value

    init(_ value: Value) {
        self._value = value
    }

    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }

    @discardableResult
    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.withLock { body(&_value) }
    }
}

private func sendUnixJSONLine(_ fd: Int32, _ json: String) {
    var one: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    let data = Data((json + "\n").utf8)
    _ = data.withUnsafeBytes { raw in
        Darwin.send(fd, raw.baseAddress, data.count, 0)
    }
}

// MARK: - Test Doubles

private final class StreamTestCoreProcess: ManagedCoreProcess, @unchecked Sendable {
    let processIdentifier: Int32
    let generation: UInt64
    let instanceId: String
    private let lock = NSLock()
    private var _running = true
    private let onOutput: @Sendable (String) -> Void
    private let onExit: @Sendable (Int32, CoreTerminationReason) -> Void

    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return _running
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
        self.onOutput = onOutput
        self.onExit = onExit
    }

    func emitOutput(_ text: String) {
        onOutput(text)
    }

    func terminate() {
        lock.lock()
        guard _running else { lock.unlock(); return }
        _running = false
        lock.unlock()
        onExit(CoreExitCode.cleanShutdown, .exit)
    }

    func forceKill() {
        lock.lock()
        guard _running else { lock.unlock(); return }
        _running = false
        lock.unlock()
        onExit(SIGKILL, .uncaughtSignal)
    }
}

private final class StubControlTransport: ControlTransport, @unchecked Sendable {
    func fetchStatus() throws -> EngineStatusPayload {
        throw ControlSocketError.connectFailed(ECONNREFUSED)
    }
    func pairWithPin(_ pin: String, name: String) throws -> PinResult { PinResult(paired: true) }
    func setupInitialCredentials(username: String, password: String) throws -> CredentialsSetupResult {
        CredentialsSetupResult(credentialsConfigured: true)
    }
    func disconnectAll() throws -> DisconnectResult { DisconnectResult(disconnected: 0) }
    func unpair(uuid: String) throws -> UnpairResult { UnpairResult(unpaired: true) }
    func requestRestart() throws -> RestartResult {
        RestartResult(restarting: true, instanceId: "stub", pid: 1, generation: 1)
    }
    func requestShutdown() throws -> ShutdownResult {
        ShutdownResult(shuttingDown: true, instanceId: "stub", pid: 1, generation: 1)
    }
    func probeSocketOccupation() -> SocketOccupationStatus { .available }
}

private final class MockControlEventStream: ControlEventStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var initialTelemetryRequested: Bool?
    private(set) var telemetryCommands: [Bool] = []
    private(set) var stopCallCount = 0
    private var handler: (@Sendable (ControlStreamEvent) -> Void)?

    func start(initialTelemetry: Bool, onEvent: @escaping @Sendable (ControlStreamEvent) -> Void) {
        lock.lock()
        initialTelemetryRequested = initialTelemetry
        handler = onEvent
        lock.unlock()
    }

    func setTelemetry(_ enabled: Bool) {
        lock.lock()
        telemetryCommands.append(enabled)
        lock.unlock()
    }

    func stop() {
        lock.lock()
        stopCallCount += 1
        handler = nil
        lock.unlock()
    }

    func push(_ event: ControlStreamEvent) {
        lock.lock()
        let cb = handler
        lock.unlock()
        cb?(event)
    }
}

private final class CountingPermissionProvider: PermissionSnapshotProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _snapshot: PermissionSnapshot
    private var _probeCount = 0

    var snapshot: PermissionSnapshot {
        get { lock.withLock { _snapshot } }
        set { lock.withLock { _snapshot = newValue } }
    }

    var probeCount: Int {
        lock.withLock { _probeCount }
    }

    init(snapshot: PermissionSnapshot) {
        self._snapshot = snapshot
    }

    func currentSnapshot() -> PermissionSnapshot {
        lock.withLock {
            _probeCount += 1
            return _snapshot
        }
    }
}

private final class MockNetworkMonitor: NetworkEndpointMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _endpoints: [NetworkEndpoint]
    private var onChange: (@MainActor ([NetworkEndpoint]) -> Void)?

    init(endpoints: [NetworkEndpoint] = []) {
        self._endpoints = endpoints
    }

    func currentEndpoints() -> [NetworkEndpoint] {
        lock.withLock { _endpoints }
    }

    func start(onChange: @escaping @MainActor ([NetworkEndpoint]) -> Void) {
        lock.withLock { self.onChange = onChange }
    }

    func stop() {
        lock.withLock { self.onChange = nil }
    }

    func emit(_ endpoints: [NetworkEndpoint]) {
        let cb = lock.withLock { () -> (@MainActor ([NetworkEndpoint]) -> Void)? in
            _endpoints = endpoints
            return onChange
        }
        if let cb {
            Task { @MainActor in cb(endpoints) }
        }
    }
}

private final class CountingLoginItemMonitor: LoginItemMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _enabled: Bool
    private var _readCount = 0

    var enabledValue: Bool {
        get { lock.withLock { _enabled } }
        set { lock.withLock { _enabled = newValue } }
    }

    var readCount: Int {
        lock.withLock { _readCount }
    }

    init(enabled: Bool = false) {
        self._enabled = enabled
    }

    var isEnabled: Bool {
        lock.withLock {
            _readCount += 1
            return _enabled
        }
    }

    var statusKey: String { enabledValue ? "enabled" : "notRegistered" }
    var statusDescription: String { enabledValue ? "Enabled" : "Disabled" }

    func setEnabled(_ enabled: Bool) throws {
        lock.withLock { _enabled = enabled }
    }

    func bridgeDictionary() -> [String: Any] {
        ["enabled": enabledValue, "status": statusKey, "statusDescription": statusDescription]
    }
}

// MARK: - Tests

@MainActor
final class ZeroPollingArchitectureTests: XCTestCase {
    private func waitUntil(
        timeout: TimeInterval = 3.0,
        pollIntervalNs: UInt64 = 10_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: pollIntervalNs)
        }
        return condition()
    }

    private func makePayload(
        proc: StreamTestCoreProcess,
        activeSessions: Int = 0,
        sessions: [ActiveSessionInfo] = [],
        pairingPending: Bool = false,
        screenCaptureAllowed: Bool = true,
        localAuthTokenGeneration: UInt64? = 1
    ) -> EngineStatusPayload {
        EngineStatusPayload(
            instanceId: proc.instanceId,
            pid: proc.processIdentifier,
            generation: proc.generation,
            version: "0.3.0",
            hostName: "Mini-M4",
            webPort: 47990,
            readiness: .ready,
            httpReady: true,
            localAuthTokenReady: true,
            localAuthTokenPath: "/tmp/token-\(proc.generation)",
            localAuthTokenGeneration: localAuthTokenGeneration,
            credentialsConfigured: true,
            remoteAccessEnabled: true,
            screenCaptureAllowed: screenCaptureAllowed,
            activeSessions: activeSessions,
            runningAppId: activeSessions > 0 ? 1 : 0,
            sessions: sessions,
            pairedClients: [],
            pairingPending: pairingPending
        )
    }

    private func makeStreamHarness(
        permissionProvider: PermissionSnapshotProviding? = nil,
        permissionBackoffIntervals: [TimeInterval] = [0.03, 0.05],
        networkMonitor: NetworkEndpointMonitoring? = nil,
        loginItemMonitor: LoginItemMonitoring? = nil,
        notificationCenter: NotificationCenter = NotificationCenter(),
        tokenLoader: ((String) throws -> String)? = nil
    ) -> (
        EngineController,
        () -> [MockControlEventStream],
        () -> [StreamTestCoreProcess]
    ) {
        let streams = LockedBox<[MockControlEventStream]>([])
        var procs: [StreamTestCoreProcess] = []
        var nextPid: Int32 = 20_000

        let controller = EngineController(
            controlSocketPath: "/tmp/mizar-stream-unit-\(UUID().uuidString)/control.sock",
            transport: StubControlTransport(),
            eventStreamFactory: { _, _ in
                let s = MockControlEventStream()
                streams.withValue { $0.append(s) }
                return s
            },
            processLauncher: { request, onOutput, onExit in
                nextPid += 1
                let proc = StreamTestCoreProcess(pid: nextPid, request: request, onOutput: onOutput, onExit: onExit)
                procs.append(proc)
                return proc
            },
            coreBinaryResolver: { URL(fileURLWithPath: "/usr/bin/true") },
            tokenLoader: tokenLoader ?? { path in "abcdef0123456789abcdef0123456789-\(path)" },
            refreshEnvironment: false,
            networkMonitor: networkMonitor,
            permissionProvider: permissionProvider,
            permissionBackoffIntervals: permissionBackoffIntervals,
            loginItemMonitor: loginItemMonitor,
            notificationCenter: notificationCenter
        )

        return (
            controller,
            { streams.value },
            { procs }
        )
    }

    // MARK: - 1. Wire Codec Verification

    func testWireCodecDecodesPushEventsAndReplies() throws {
        let stateLine = Data("""
        {"event":"state","state_seq":7,"data":{"instanceId":"mizar-g1","pid":123,"generation":1,"version":"0.3.0","hostName":"Mac","webPort":47990,"readiness":"ready","httpReady":true,"localAuthTokenReady":true,"localAuthTokenPath":"/tmp/t","localAuthTokenGeneration":3,"credentialsConfigured":true,"remoteAccessEnabled":false,"screenCaptureAllowed":true,"activeSessions":0,"runningAppId":0,"sessions":[],"pairedClients":[]}}
        """.utf8)
        let decodedState = try ControlStreamCodec.decodeLine(stateLine)
        guard case .stateEvent(let seq, let payload) = decodedState else {
            return XCTFail("Expected .stateEvent, got \(decodedState)")
        }
        XCTAssertEqual(seq, 7)
        XCTAssertEqual(payload.localAuthTokenGeneration, 3)

        let telemetryLine = Data("""
        {"event":"telemetry","state_seq":7,"data":{"activeSessions":1,"sessions":[{"id":"s1","clientName":"iPad","appName":"Desktop","address":"10.0.0.2","transport":"webrtc","width":1920,"height":1080,"fps":120,"scale":2.0,"bitrateKbps":25000}]}}
        """.utf8)
        let decodedTelemetry = try ControlStreamCodec.decodeLine(telemetryLine)
        guard case .telemetryEvent(let tSeq, let tPayload) = decodedTelemetry else {
            return XCTFail("Expected .telemetryEvent, got \(decodedTelemetry)")
        }
        XCTAssertEqual(tSeq, 7)
        XCTAssertEqual(tPayload.activeSessions, 1)
        XCTAssertEqual(tPayload.sessions.first?.bitrateKbps, 25000)

        let revokedLine = Data("""
        {"event":"permissionRevoked","state_seq":8,"data":{"permission":"screenRecording","reason":"SCStream stopped"}}
        """.utf8)
        let decodedRevoked = try ControlStreamCodec.decodeLine(revokedLine)
        XCTAssertEqual(
            decodedRevoked,
            .permissionRevokedEvent(stateSeq: 8, payload: PermissionRevokedPayload(permission: "screenRecording", reason: "SCStream stopped"))
        )

        let unknownEvent = Data("""
        {"event":"futureMetric","state_seq":9,"data":{"foo":"bar"}}
        """.utf8)
        XCTAssertEqual(try ControlStreamCodec.decodeLine(unknownEvent), .unknownEvent(name: "futureMetric", stateSeq: 9))

        let subscribeReply = Data("""
        {"ok":true,"id":"sub-1","data":{"subscribed":true,"telemetry":false,"protocolVersion":1,"state_seq":7}}
        """.utf8)
        guard case .reply(let id, let ok, let raw) = try ControlStreamCodec.decodeLine(subscribeReply) else {
            return XCTFail("Expected reply")
        }
        XCTAssertEqual(id, "sub-1")
        XCTAssertTrue(ok)
        let sub = try ControlSocketClient.decodeEnvelope(raw, as: SubscribeResult.self)
        XCTAssertEqual(sub, SubscribeResult(subscribed: true, telemetry: false, protocolVersion: 1, stateSeq: 7))

        let intIdPong = Data("""
        {"ok":true,"id":42,"data":{"pong":true,"state_seq":7}}
        """.utf8)
        guard case .reply(let intId, let pongOk, let pongRaw) = try ControlStreamCodec.decodeLine(intIdPong) else {
            return XCTFail("Expected reply")
        }
        XCTAssertEqual(intId, "42")
        XCTAssertTrue(pongOk)
        let pong = try ControlSocketClient.decodeEnvelope(pongRaw, as: PongResult.self)
        XCTAssertEqual(pong, PongResult(pong: true, stateSeq: 7))
    }

    // MARK: - 2. Event Stream Updates, Deduplication, Token Rotation & Reconnect

    func testEventStreamUpdatesDeduplicationAndReconnect() async {
        var tokenCounter = 0
        let (engine, getStreams, getProcs) = makeStreamHarness(tokenLoader: { path in
            tokenCounter += 1
            return "tokenvalue0123456789abcdef-\(tokenCounter)-\(path)"
        })

        engine.start()
        let stream = try! XCTUnwrap(getStreams().first)
        let proc = try! XCTUnwrap(getProcs().first)

        // Initial subscribe + state_seq 1
        stream.push(.subscribed(SubscribeResult(subscribed: true, telemetry: false, protocolVersion: 1, stateSeq: 1)))
        stream.push(.state(stateSeq: 1, payload: makePayload(proc: proc, activeSessions: 0, localAuthTokenGeneration: 1)))

        let becameRunning = await waitUntil { engine.lifecycle == .running && engine.tokenGeneration == 1 }
        XCTAssertTrue(becameRunning)
        XCTAssertEqual(tokenCounter, 1)

        // Stale state_seq <= 1 must be ignored even if payload differs!
        let staleSession = ActiveSessionInfo(
            id: "stale", clientName: "Ghost", appName: "Desktop", address: "10.0.0.9",
            transport: "webrtc", width: 1920, height: 1080, fps: 60, scale: 1.0, bitrateKbps: 10000
        )
        stream.push(.state(stateSeq: 1, payload: makePayload(proc: proc, activeSessions: 1, sessions: [staleSession])))
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(engine.lifecycle, .running, "Duplicate state_seq must be dropped")
        XCTAssertEqual(engine.status?.activeSessions, 0)

        // Live token rotation (localAuthTokenGeneration 1 -> 2) reloads token cleanly.
        stream.push(.state(stateSeq: 2, payload: makePayload(proc: proc, activeSessions: 0, localAuthTokenGeneration: 2)))
        let rotated = await waitUntil { engine.tokenGeneration == 2 }
        XCTAssertTrue(rotated)
        XCTAssertEqual(tokenCounter, 2)

        // Simulate disconnect + reconnect: subscribed resets lastStateSeq = 0 so seq 1 after reconnect applies!
        stream.push(.connectionError(.emptyResponse))
        let degraded = await waitUntil { engine.consecutivePollFailures == 1 }
        XCTAssertTrue(degraded)

        let liveSession = ActiveSessionInfo(
            id: "live-1", clientName: "iPad Pro", appName: "Desktop", address: "192.168.1.20",
            transport: "webrtc", width: 2560, height: 1600, fps: 120, scale: 2.0, bitrateKbps: 35000
        )
        stream.push(.subscribed(SubscribeResult(subscribed: true, telemetry: false, protocolVersion: 1, stateSeq: 1)))
        stream.push(.state(stateSeq: 1, payload: makePayload(proc: proc, activeSessions: 1, sessions: [liveSession], localAuthTokenGeneration: 2)))

        let recovered = await waitUntil { engine.lifecycle == .streaming(1) && engine.consecutivePollFailures == 0 }
        XCTAssertTrue(recovered)
        XCTAssertEqual(engine.status?.sessions.first?.id, "live-1")
        // Unchanged localAuthTokenGeneration must not re-read token file unnecessarily.
        XCTAssertEqual(tokenCounter, 2)

        engine.stop()
        XCTAssertGreaterThanOrEqual(stream.stopCallCount, 1)
    }

    // MARK: - 3. Zero objectWillChange on Duplicate State & Heartbeat Pong

    func testZeroObjectWillChangeOnDuplicateStateAndHeartbeat() async {
        let (engine, getStreams, getProcs) = makeStreamHarness()
        engine.start()
        let stream = try! XCTUnwrap(getStreams().first)
        let proc = try! XCTUnwrap(getProcs().first)

        let steadyPayload = makePayload(proc: proc, activeSessions: 0)
        stream.push(.subscribed(SubscribeResult(subscribed: true, telemetry: false, protocolVersion: 1, stateSeq: 1)))
        stream.push(.state(stateSeq: 1, payload: steadyPayload))

        let ready = await waitUntil { engine.lifecycle == .running && engine.tokenReady }
        XCTAssertTrue(ready)

        var engineWillChangeCount = 0
        var presenceWillChangeCount = 0
        let c1 = engine.objectWillChange.sink { engineWillChangeCount += 1 }
        let c2 = engine.menuBarPresence.objectWillChange.sink { presenceWillChangeCount += 1 }
        defer { c1.cancel(); c2.cancel() }

        // 1. Duplicate state_seq
        stream.push(.state(stateSeq: 1, payload: steadyPayload))
        // 2. Higher state_seq with identical payload
        stream.push(.state(stateSeq: 2, payload: steadyPayload))
        // 3. Multiple keepalive pongs
        for _ in 0..<5 {
            stream.push(.pong(stateSeq: 2))
        }
        // 4. Identical telemetry payload
        stream.push(.telemetry(stateSeq: 2, payload: ControlTelemetryPayload(activeSessions: 0, sessions: [])))
        // 5. Telemetry toggle confirmation
        stream.push(.telemetryToggled(false))

        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(engineWillChangeCount, 0, "Duplicate state and heartbeat pongs must emit ZERO objectWillChange")
        XCTAssertEqual(presenceWillChangeCount, 0, "MenuBarPresence must emit ZERO objectWillChange on duplicate state/heartbeat")

        engine.stop()
    }

    // MARK: - 4. MenuBarPresence Isolation

    func testMenuBarPresenceIsolatedFromHighFrequencyTelemetryLogsAndEndpoints() async {
        let netMonitor = MockNetworkMonitor(endpoints: [
            NetworkEndpoint(interfaceName: "en0", address: "192.168.1.10", kind: .lan)
        ])
        let loginMonitor = CountingLoginItemMonitor(enabled: false)
        let (engine, getStreams, getProcs) = makeStreamHarness(
            networkMonitor: netMonitor,
            loginItemMonitor: loginMonitor
        )

        engine.start()
        let stream = try! XCTUnwrap(getStreams().first)
        let proc = try! XCTUnwrap(getProcs().first)

        let baseSession = ActiveSessionInfo(
            id: "s1", clientName: "MacBook", appName: "Desktop", address: "192.168.1.50",
            transport: "webrtc", width: 2560, height: 1440, fps: 60, scale: 2.0, bitrateKbps: 15000
        )
        stream.push(.subscribed(SubscribeResult(subscribed: true, telemetry: true, protocolVersion: 1, stateSeq: 1)))
        stream.push(.state(stateSeq: 1, payload: makePayload(proc: proc, activeSessions: 1, sessions: [baseSession])))

        let streaming = await waitUntil { engine.lifecycle == .streaming(1) && engine.menuBarPresence.state.isStreaming }
        XCTAssertTrue(streaming)
        XCTAssertEqual(engine.menuBarPresence.state.symbolName, "play.tv.fill")
        XCTAssertFalse(engine.menuBarPresence.state.hasAlert)

        var presenceChanges = 0
        var engineChanges = 0
        let c1 = engine.menuBarPresence.objectWillChange.sink { presenceChanges += 1 }
        let c2 = engine.objectWillChange.sink { engineChanges += 1 }
        defer { c1.cancel(); c2.cancel() }

        // High-frequency telemetry bitrate/fps changes, log chunks, endpoint changes, login toggle
        for (bitrate, fps) in [(22000, 90), (35000, 120), (42000, 120)] {
            let updated = ActiveSessionInfo(
                id: "s1", clientName: "MacBook", appName: "Desktop", address: "192.168.1.50",
                transport: "webrtc", width: 2560, height: 1440, fps: fps, scale: 2.0, bitrateKbps: bitrate
            )
            stream.push(.telemetry(stateSeq: 1, payload: ControlTelemetryPayload(activeSessions: 1, sessions: [updated])))
        }
        proc.emitOutput("[info] encoder bitrate adjusted\n")
        netMonitor.emit([
            NetworkEndpoint(interfaceName: "en0", address: "192.168.1.10", kind: .lan),
            NetworkEndpoint(interfaceName: "utun4", address: "100.88.1.2", kind: .tailscale)
        ])
        engine.toggleLoginItem(true)

        let updatedAll = await waitUntil {
            engine.status?.sessions.first?.bitrateKbps == 42000 && engine.endpoints.count == 2
        }
        XCTAssertTrue(updatedAll)
        XCTAssertGreaterThan(engineChanges, 0, "EngineController itself should receive telemetry & endpoint updates")
        XCTAssertEqual(presenceChanges, 0, "MenuBarPresence must NOT invalidate on telemetry, logs, endpoints, or login item")

        // Real menu-bar-relevant state change: stop streaming + pairingPending -> updates MenuBarPresence!
        stream.push(.state(stateSeq: 2, payload: makePayload(proc: proc, activeSessions: 0, pairingPending: true)))
        let pairingShown = await waitUntil { engine.menuBarPresence.state.pairingPending }
        XCTAssertTrue(pairingShown)
        XCTAssertEqual(engine.menuBarPresence.state.symbolName, "person.badge.plus")
        XCTAssertEqual(presenceChanges, 1)

        engine.stop()
    }

    // MARK: - 5. Telemetry Subscribe/Unsubscribe Driven by UI Visibility

    func testTelemetrySubscribeUnsubscribeDrivenByUIVisibility() async {
        let (engine, getStreams, _) = makeStreamHarness()

        XCTAssertFalse(engine.isTelemetrySubscribed)
        engine.start()
        let stream = try! XCTUnwrap(getStreams().first)
        XCTAssertEqual(stream.initialTelemetryRequested, false)

        // Popover opens -> enables telemetry
        engine.setUIVisible(true, source: .popover)
        XCTAssertTrue(engine.isTelemetrySubscribed)
        XCTAssertEqual(stream.telemetryCommands, [true])

        // Console opens while popover is open -> no duplicate command
        engine.setUIVisible(true, source: .consoleWindow)
        XCTAssertTrue(engine.isTelemetrySubscribed)
        XCTAssertEqual(stream.telemetryCommands, [true])

        // Popover closes while console remains visible -> stays subscribed
        engine.setUIVisible(false, source: .popover)
        XCTAssertTrue(engine.isTelemetrySubscribed)
        XCTAssertEqual(stream.telemetryCommands, [true])

        // Console closes -> all UI hidden -> unsubscribes telemetry
        engine.setUIVisible(false, source: .consoleWindow)
        XCTAssertFalse(engine.isTelemetrySubscribed)
        XCTAssertEqual(stream.telemetryCommands, [true, false])

        // Closing again is idempotent
        engine.setUIVisible(false, source: .consoleWindow)
        XCTAssertEqual(stream.telemetryCommands, [true, false])

        engine.stop()
    }

    // MARK: - 6. Zero TCC Polling Once coreReady == true + Permission Revoked Push

    func testZeroTCCPollingOnceCoreReadyAndBackoffOnlyWhileOnboardingOpen() async {
        let center = NotificationCenter()

        // Case A: coreReady == true -> ZERO periodic TCC polling ever!
        let readyProvider = CountingPermissionProvider(
            snapshot: PermissionSnapshot(screenRecording: true, accessibility: true, microphoneGranted: false)
        )
        let (engineReady, getStreamsReady, getProcsReady) = makeStreamHarness(
            permissionProvider: readyProvider,
            permissionBackoffIntervals: [0.02, 0.03],
            notificationCenter: center
        )
        XCTAssertEqual(readyProvider.probeCount, 1, "Initial launch probe")
        XCTAssertFalse(engineReady.isPermissionPollingActive)

        // Opening onboarding when already coreReady does one immediate check and starts NO timer.
        engineReady.setPermissionUIVisible(true)
        XCTAssertEqual(readyProvider.probeCount, 2)
        XCTAssertFalse(engineReady.isPermissionPollingActive)

        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(readyProvider.probeCount, 2, "ZERO periodic TCC polling allowed when coreReady == true")

        // App activation triggers exactly one on-demand check and no timer.
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        let checkedOnActivate = await waitUntil { readyProvider.probeCount == 3 }
        XCTAssertTrue(checkedOnActivate)
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(readyProvider.probeCount, 3)

        // Core pushes permissionRevoked -> immediately updates permissions & MenuBarPresence!
        // The permission UI is closed, because its next check would read "granted" from the provider again.
        engineReady.setPermissionUIVisible(false)
        engineReady.start()
        let stream = try! XCTUnwrap(getStreamsReady().first)
        let proc = try! XCTUnwrap(getProcsReady().first)
        stream.push(.subscribed(SubscribeResult(subscribed: true, telemetry: false, protocolVersion: 1, stateSeq: 1)))
        stream.push(.state(stateSeq: 1, payload: makePayload(proc: proc)))
        let running = await waitUntil { engineReady.lifecycle == .running }
        XCTAssertTrue(running)

        var revokedEvents: [MizarHostEvent] = []
        let sub = engineReady.hostEvents.sink { if $0.type == "permissionRevoked" { revokedEvents.append($0) } }
        defer { sub.cancel() }

        stream.push(.permissionRevoked(stateSeq: 2, payload: PermissionRevokedPayload(permission: "screenRecording", reason: "TCC revoked")))
        let revokedApplied = await waitUntil {
            !engineReady.permissions.screenRecording && engineReady.menuBarPresence.state.hasAlert && revokedEvents.count == 1
        }
        XCTAssertTrue(revokedApplied)
        engineReady.stop()

        // Case B: coreReady == false -> zero polling while UI closed, gentle backoff while UI open, stops immediately once granted!
        let missingProvider = CountingPermissionProvider(
            snapshot: PermissionSnapshot(screenRecording: true, accessibility: false, microphoneGranted: false)
        )
        let (engineMissing, _, _) = makeStreamHarness(
            permissionProvider: missingProvider,
            permissionBackoffIntervals: [0.025, 0.035],
            notificationCenter: NotificationCenter()
        )
        XCTAssertEqual(missingProvider.probeCount, 1)
        XCTAssertFalse(engineMissing.isPermissionPollingActive)

        // While permission UI is closed, ZERO periodic polling occurs.
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(missingProvider.probeCount, 1, "No TCC polling while permission UI is closed")

        // Open permission UI -> gentle backoff starts.
        engineMissing.setPermissionUIVisible(true)
        XCTAssertTrue(engineMissing.isPermissionPollingActive)
        let polledAtLeastOnce = await waitUntil { missingProvider.probeCount >= 3 }
        XCTAssertTrue(polledAtLeastOnce)

        // User grants Accessibility -> backoff detects grant and immediately stops!
        missingProvider.snapshot = PermissionSnapshot(screenRecording: true, accessibility: true, microphoneGranted: false)
        let becameCoreReady = await waitUntil { engineMissing.permissions.coreReady && !engineMissing.isPermissionPollingActive }
        XCTAssertTrue(becameCoreReady)

        let probesAfterGrant = missingProvider.probeCount
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(missingProvider.probeCount, probesAfterGrant, "TCC polling must stop immediately once coreReady == true")
        XCTAssertFalse(engineMissing.isPermissionPollingActive)
    }

    func testPermissionChecksBackOffWhileThePermissionStaysMissing() async {
        let provider = CountingPermissionProvider(
            snapshot: PermissionSnapshot(screenRecording: true, accessibility: false, microphoneGranted: false)
        )
        let monitor = PermissionMonitor(provider: provider, backoffIntervals: [0.02, 30.0])
        monitor.setPermissionUIOpen(true)
        let retried = await waitUntil { provider.probeCount == 2 }
        XCTAssertTrue(retried)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(provider.probeCount, 2, "The second retry must use the next, longer interval")

        // Reopening starts over with the short interval.
        monitor.setPermissionUIOpen(false)
        monitor.setPermissionUIOpen(true)
        let restarted = await waitUntil { provider.probeCount == 4 }
        XCTAssertTrue(restarted)
        monitor.stop()
    }

    // MARK: - 7. Network Debounce & Login Item Activation Refresh

    func testNetworkMonitorDebouncesRapidPathChangesAndLoginItemRefreshesOnActivation() async {
        struct DiscoverState {
            var count = 0
            var list = [NetworkEndpoint(interfaceName: "en0", address: "192.168.1.10", kind: .lan)]
        }
        let state = LockedBox(DiscoverState())

        let monitor = NWNetworkEndpointMonitor(debounceInterval: 0.05) {
            state.withValue {
                $0.count += 1
                return $0.list
            }
        }
        _ = monitor.currentEndpoints() // initial count = 1

        var delivered: [[NetworkEndpoint]] = []
        monitor.start { eps in
            delivered.append(eps)
        }
        defer { monitor.stop() }

        // Fire 5 rapid path changes with a new endpoint -> should coalesce into 1 debounced discovery!
        state.withValue {
            $0.list = [NetworkEndpoint(interfaceName: "en0", address: "192.168.1.25", kind: .lan)]
        }
        for _ in 0..<5 {
            monitor.triggerPathChangeForTesting()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        let gotUpdate = await waitUntil { delivered.count == 1 }
        XCTAssertTrue(gotUpdate)
        XCTAssertEqual(delivered.first?.first?.address, "192.168.1.25")
        XCTAssertLessThanOrEqual(state.value.count, 3)

        // Login item monitor refreshes only on launch, toggle, and didBecomeActive (zero polling).
        let center = NotificationCenter()
        let loginMonitor = CountingLoginItemMonitor(enabled: false)
        let (engine, _, _) = makeStreamHarness(loginItemMonitor: loginMonitor, notificationCenter: center)
        let readsAfterInit = loginMonitor.readCount
        XCTAssertFalse(engine.loginItemEnabled)

        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(loginMonitor.readCount, readsAfterInit, "LoginItem must not be polled in background")

        loginMonitor.enabledValue = true
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        let refreshed = await waitUntil { engine.loginItemEnabled == true }
        XCTAssertTrue(refreshed)
    }

    // MARK: - 8. End-to-End Real Unix Socket Duplex Stream (Subscribe, Telemetry, Ping/Pong, Reconnect)

    func testRealUnixControlEventStreamSubscribeTelemetryPingAndReconnect() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("mz-dux-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sockPath = tempDir.appendingPathComponent("control.sock").path
        let serverFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFd, 0)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(sockPath.utf8CString)
        let maxSunPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxSunPathLen) { dest in
                for i in 0..<pathBytes.count { dest[i] = pathBytes[i] }
            }
        }
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(serverFd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bindRC, 0)
        XCTAssertEqual(Darwin.listen(serverFd, 4), 0)

        struct ServerState {
            var stopServer = false
            var acceptedCount = 0
            var subscribeTelemetryFlags: [Bool] = []
            var receivedSetTelemetry: [Bool] = []
            var pingCount = 0
        }
        let serverState = LockedBox(ServerState())

        let serverQueue = DispatchQueue(label: "test.unix.stream.server")
        serverQueue.async {
            defer { Darwin.close(serverFd) }
            while !serverState.value.stopServer {
                var pfd = pollfd(fd: serverFd, events: Int16(POLLIN), revents: 0)
                if poll(&pfd, 1, 50) <= 0 { continue }
                let clientFd = Darwin.accept(serverFd, nil, nil)
                if clientFd < 0 { continue }
                let connIndex = serverState.withValue { s -> Int in
                    s.acceptedCount += 1
                    return s.acceptedCount
                }

                var buf = Data()
                var chunk = [UInt8](repeating: 0, count: 2048)
                var closeThisConn = false

                while !serverState.value.stopServer && !closeThisConn {
                    var cpfd = pollfd(fd: clientFd, events: Int16(POLLIN), revents: 0)
                    let rc = poll(&cpfd, 1, 50)
                    if rc < 0 { break }
                    if rc == 0 { continue }
                    let n = Darwin.recv(clientFd, &chunk, chunk.count, 0)
                    if n <= 0 { break }
                    buf.append(chunk, count: n)

                    while let nl = buf.firstIndex(of: 0x0A) {
                        let line = Data(buf.prefix(upTo: nl))
                        buf.removeSubrange(buf.startIndex...nl)
                        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                              let cmd = obj["cmd"] as? String else { continue }
                        let idField = obj["id"] as? String ?? ""

                        if cmd == "subscribe" {
                            let tel = obj["telemetry"] as? Bool ?? false
                            serverState.withValue { $0.subscribeTelemetryFlags.append(tel) }
                            sendUnixJSONLine(clientFd, #"{"ok":true,"id":"\#(idField)","data":{"subscribed":true,"telemetry":\#(tel ? "true" : "false"),"protocolVersion":1,"state_seq":1}}"#)
                            sendUnixJSONLine(clientFd, #"{"event":"state","state_seq":1,"data":{"instanceId":"real-sock-1","pid":555,"generation":1,"version":"0.3.0","hostName":"SockMac","webPort":47990,"readiness":"ready","httpReady":true,"localAuthTokenReady":true,"localAuthTokenPath":"/tmp/t","credentialsConfigured":true,"remoteAccessEnabled":false,"screenCaptureAllowed":true,"activeSessions":0,"runningAppId":0,"sessions":[],"pairedClients":[]}}"#)
                        } else if cmd == "set_telemetry" {
                            let tel = obj["telemetry"] as? Bool ?? false
                            serverState.withValue { $0.receivedSetTelemetry.append(tel) }
                            sendUnixJSONLine(clientFd, #"{"ok":true,"id":"\#(idField)","data":{"telemetry":\#(tel ? "true" : "false")}}"#)
                            if tel {
                                sendUnixJSONLine(clientFd, #"{"event":"telemetry","state_seq":1,"data":{"activeSessions":1,"sessions":[{"id":"s1","clientName":"iPad","appName":"Desktop","address":"10.0.0.5","transport":"webrtc","width":1920,"height":1080,"fps":120,"scale":2.0,"bitrateKbps":24000}]}}"#)
                            }
                        } else if cmd == "ping" {
                            let pings = serverState.withValue { s -> Int in
                                s.pingCount += 1
                                return s.pingCount
                            }
                            sendUnixJSONLine(clientFd, #"{"ok":true,"id":"\#(idField)","data":{"pong":true,"state_seq":1}}"#)
                            if connIndex == 1 && pings == 1 {
                                // Push permissionRevoked then abruptly close to test automatic reconnect!
                                sendUnixJSONLine(clientFd, #"{"event":"permissionRevoked","state_seq":2,"data":{"permission":"screenRecording","reason":"revoked in test"}}"#)
                                closeThisConn = true
                                break
                            }
                        } else if cmd == "unsubscribe" {
                            sendUnixJSONLine(clientFd, #"{"ok":true,"id":"\#(idField)","data":{"subscribed":false}}"#)
                            closeThisConn = true
                            break
                        }
                    }
                }
                Darwin.close(clientFd)
            }
        }

        defer {
            serverState.withValue { $0.stopServer = true }
        }

        let policy = EngineHealthPolicy(
            keepaliveIntervalSeconds: 0.15,
            keepaliveTimeoutSeconds: 1.0,
            reconnectInitialDelaySeconds: 0.05,
            reconnectMaxDelaySeconds: 0.2
        )
        let stream = UnixControlEventStream(socketPath: sockPath, policy: policy)
        defer { stream.stop() }

        struct ClientEvents {
            var receivedStateCount = 0
            var receivedTelemetryBitrate: Int?
            var receivedPongCount = 0
            var receivedRevokedPermission: String?
            var subscribeCount = 0
        }
        let clientEvents = LockedBox(ClientEvents())

        stream.start(initialTelemetry: false) { event in
            clientEvents.withValue { state in
                switch event {
                case .subscribed:
                    state.subscribeCount += 1
                case .state:
                    state.receivedStateCount += 1
                case .telemetry(_, let payload):
                    state.receivedTelemetryBitrate = payload.sessions.first?.bitrateKbps
                case .pong:
                    state.receivedPongCount += 1
                case .permissionRevoked(_, let payload):
                    state.receivedRevokedPermission = payload.permission
                case .telemetryToggled, .connectionError:
                    break
                }
            }
        }

        // Wait for initial subscribe + state
        let initialReady = await waitUntil(timeout: 3.0) {
            let e = clientEvents.value
            return e.subscribeCount >= 1 && e.receivedStateCount >= 1
        }
        XCTAssertTrue(initialReady)

        // Toggle telemetry on -> should receive live telemetry event!
        stream.setTelemetry(true)
        let gotTelemetry = await waitUntil(timeout: 3.0) {
            clientEvents.value.receivedTelemetryBitrate == 24000
        }
        XCTAssertTrue(gotTelemetry)

        // Wait for keepalive ping/pong, permissionRevoked, server-side close, and automatic reconnect with telemetry=true!
        let reconnected = await waitUntil(timeout: 4.0) {
            let e = clientEvents.value
            return e.receivedPongCount >= 1
                && e.receivedRevokedPermission == "screenRecording"
                && e.subscribeCount >= 2
        }
        XCTAssertTrue(reconnected)
        XCTAssertEqual(Array(serverState.value.subscribeTelemetryFlags.prefix(2)), [false, true])
        XCTAssertEqual(serverState.value.receivedSetTelemetry, [true])
    }

    // MARK: - 9. FIFO Wire Ordering on Reconnect & Rapid Telemetry Toggle Stability

    func testBackToBackReconnectSubscribedAndSameStateSeqAppliesInStrictFIFOOrder() async {
        let (engine, getStreams, getProcs) = makeStreamHarness()
        engine.start()
        let stream = try! XCTUnwrap(getStreams().first)
        let proc = try! XCTUnwrap(getProcs().first)

        stream.push(.subscribed(SubscribeResult(subscribed: true, telemetry: false, protocolVersion: 1, stateSeq: 5)))
        stream.push(.state(stateSeq: 5, payload: makePayload(proc: proc, activeSessions: 0)))
        let running = await waitUntil { engine.lifecycle == .running }
        XCTAssertTrue(running)

        // Repeat disconnect -> back-to-back (.subscribed, .state(5)) from a background thread to verify strict FIFO order.
        for round in 0..<10 {
            let expectedSessions = (round % 2 == 0) ? 1 : 0
            let sessionList: [ActiveSessionInfo] = expectedSessions == 1
                ? [ActiveSessionInfo(
                    id: "s-\(round)", clientName: "iPad", appName: "Desktop", address: "10.0.0.1",
                    transport: "webrtc", width: 1920, height: 1080, fps: 60, scale: 1.0, bitrateKbps: 15000
                )]
                : []
            let payload = makePayload(proc: proc, activeSessions: expectedSessions, sessions: sessionList)

            DispatchQueue.global(qos: .userInitiated).async {
                stream.push(.connectionError(.emptyResponse))
                stream.push(.subscribed(SubscribeResult(subscribed: true, telemetry: false, protocolVersion: 1, stateSeq: 5)))
                stream.push(.state(stateSeq: 5, payload: payload))
            }

            let recovered = await waitUntil {
                engine.consecutivePollFailures == 0 && engine.status?.activeSessions == expectedSessions
            }
            XCTAssertTrue(recovered, "Round \(round): .state(5) must execute strictly after .subscribed resets lastStateSeq")
        }

        engine.stop()
    }

    func testRapidTelemetryTogglesDoNotCauseSpuriousExtraSetTelemetryRoundTrip() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("mz-rapid-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sockPath = tempDir.appendingPathComponent("control.sock").path
        let serverFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFd, 0)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(sockPath.utf8CString)
        let maxSunPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxSunPathLen) { dest in
                for i in 0..<pathBytes.count { dest[i] = pathBytes[i] }
            }
        }
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(serverFd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bindRC, 0)
        XCTAssertEqual(Darwin.listen(serverFd, 4), 0)

        struct RapidServerState {
            var stop = false
            var setTelemetryCalls: [Bool] = []
        }
        let state = LockedBox(RapidServerState())

        DispatchQueue(label: "test.rapid.telemetry.server").async {
            defer { Darwin.close(serverFd) }
            while !state.value.stop {
                var pfd = pollfd(fd: serverFd, events: Int16(POLLIN), revents: 0)
                if poll(&pfd, 1, 50) <= 0 { continue }
                let clientFd = Darwin.accept(serverFd, nil, nil)
                if clientFd < 0 { continue }
                defer { Darwin.close(clientFd) }

                var buf = Data()
                var chunk = [UInt8](repeating: 0, count: 2048)
                var heldTrueReply: String?

                while !state.value.stop {
                    var cpfd = pollfd(fd: clientFd, events: Int16(POLLIN), revents: 0)
                    let rc = poll(&cpfd, 1, 50)
                    if rc < 0 { break }
                    if rc == 0 { continue }
                    let n = Darwin.recv(clientFd, &chunk, chunk.count, 0)
                    if n <= 0 { break }
                    buf.append(chunk, count: n)

                    while let nl = buf.firstIndex(of: 0x0A) {
                        let line = Data(buf.prefix(upTo: nl))
                        buf.removeSubrange(buf.startIndex...nl)
                        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                              let cmd = obj["cmd"] as? String else { continue }
                        let idField = obj["id"] as? String ?? ""

                        if cmd == "subscribe" {
                            sendUnixJSONLine(clientFd, #"{"ok":true,"id":"\#(idField)","data":{"subscribed":true,"telemetry":false,"protocolVersion":1,"state_seq":1}}"#)
                        } else if cmd == "set_telemetry" {
                            let tel = obj["telemetry"] as? Bool ?? false
                            state.withValue { $0.setTelemetryCalls.append(tel) }
                            if tel && heldTrueReply == nil {
                                // Hold the first `true` reply until the `false` request arrives so they overlap in flight!
                                heldTrueReply = #"{"ok":true,"id":"\#(idField)","data":{"telemetry":true}}"#
                            } else {
                                if let delayed = heldTrueReply {
                                    heldTrueReply = nil
                                    sendUnixJSONLine(clientFd, delayed)
                                }
                                sendUnixJSONLine(clientFd, #"{"ok":true,"id":"\#(idField)","data":{"telemetry":\#(tel ? "true" : "false")}}"#)
                            }
                        } else if cmd == "unsubscribe" {
                            sendUnixJSONLine(clientFd, #"{"ok":true,"id":"\#(idField)","data":{"subscribed":false}}"#)
                            return
                        }
                    }
                }
            }
        }
        defer { state.withValue { $0.stop = true } }

        let stream = UnixControlEventStream(socketPath: sockPath, policy: EngineHealthPolicy())
        defer { stream.stop() }

        let subscribed = LockedBox(false)
        let toggleConfirmations = LockedBox<[Bool]>([])
        stream.start(initialTelemetry: false) { event in
            switch event {
            case .subscribed:
                subscribed.value = true
            case .telemetryToggled(let val):
                toggleConfirmations.withValue { $0.append(val) }
            default:
                break
            }
        }

        let isSub = await waitUntil { subscribed.value }
        XCTAssertTrue(isSub)

        // Send true, wait until server receives it (reply still held in flight), then immediately send false!
        stream.setTelemetry(true)
        let firstSent = await waitUntil { state.value.setTelemetryCalls == [true] }
        XCTAssertTrue(firstSent)

        stream.setTelemetry(false)
        let bothReplied = await waitUntil { toggleConfirmations.value == [true, false] }
        XCTAssertTrue(bothReplied)

        // Wait briefly to verify the stale `true` reply did NOT trigger a spurious 3rd `set_telemetry(false)` round-trip!
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(state.value.setTelemetryCalls, [true, false])
    }
}
