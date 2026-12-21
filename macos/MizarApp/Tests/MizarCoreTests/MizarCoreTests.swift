import Darwin
import Foundation
import XCTest
@testable import MizarCore

final class MizarCoreTests: XCTestCase {
    func testNetworkEndpointClassification() {
        XCTAssertEqual(NetworkDiscovery.classify(interfaceName: "en0", ipv4Address: "192.168.1.50"), .lan)
        XCTAssertEqual(NetworkDiscovery.classify(interfaceName: "en1", ipv4Address: "10.0.0.12"), .lan)
        XCTAssertEqual(NetworkDiscovery.classify(interfaceName: "en0", ipv4Address: "172.16.5.2"), .lan)

        XCTAssertEqual(NetworkDiscovery.classify(interfaceName: "utun4", ipv4Address: "100.88.12.34"), .tailscale)
        XCTAssertEqual(NetworkDiscovery.classify(interfaceName: "utun3", ipv4Address: "10.88.0.2"), .tailscale)
        XCTAssertEqual(NetworkDiscovery.classify(interfaceName: "wg0", ipv4Address: "10.66.66.2"), .tailscale)

        XCTAssertNil(NetworkDiscovery.classify(interfaceName: "lo0", ipv4Address: "127.0.0.1"))
        XCTAssertNil(NetworkDiscovery.classify(interfaceName: "en0", ipv4Address: "169.254.10.20"))
        XCTAssertNil(NetworkDiscovery.classify(interfaceName: "en0", ipv4Address: "8.8.8.8"))
    }

    func testUnifiedIPCContractDecodingAndViolations() throws {
        // Real C++ local_control status fixture (single current contract, no legacy aliases).
        let cppStatusFixture = """
        {
          "ok": true,
          "data": {
            "instanceId": "mizar-g2-abcd1234",
            "pid": 42420,
            "generation": 2,
            "version": "0.3.0",
            "hostName": "Studio-M4",
            "webPort": 47990,
            "readiness": "ready",
            "httpReady": true,
            "localAuthTokenReady": true,
            "localAuthTokenPath": "/tmp/mizar-test/local-auth.token",
            "credentialsConfigured": true,
            "remoteAccessEnabled": true,
            "screenCaptureAllowed": true,
            "activeSessions": 1,
            "runningAppId": 1,
            "pairingPending": true,
            "streamEvents": [{ "sequence": 8, "sessionId": "webrtc-1", "kind": "started" }],
            "sessions": [
              {
                "id": "webrtc-1",
                "clientName": "iPad Pro",
                "appName": "Desktop",
                "address": "192.168.1.50",
                "transport": "webrtc",
                "width": 2560,
                "height": 1600,
                "fps": 120,
                "scale": 1.0,
                "bitrateKbps": 38000
              }
            ],
            "pairedClients": [
              { "uuid": "abc-123", "name": "iPad Pro" }
            ]
          }
        }
        """.data(using: .utf8)!

        let status = try ControlSocketClient.decodeEnvelope(cppStatusFixture, as: EngineStatusPayload.self)
        XCTAssertEqual(status.instanceId, "mizar-g2-abcd1234")
        XCTAssertEqual(status.pid, 42420)
        XCTAssertEqual(status.generation, 2)
        XCTAssertEqual(status.hostName, "Studio-M4")
        XCTAssertEqual(status.readiness, .ready)
        XCTAssertTrue(status.httpReady)
        XCTAssertTrue(status.remoteAccessEnabled)
        XCTAssertTrue(status.localAuthTokenReady)
        XCTAssertEqual(status.localAuthTokenPath, "/tmp/mizar-test/local-auth.token")
        XCTAssertTrue(status.pairingPending)
        XCTAssertEqual(status.streamEvents, [StreamEvent(sequence: 8, sessionId: "webrtc-1", kind: "started")])
        XCTAssertEqual(status.sessions.count, 1)
        XCTAssertEqual(status.sessions.first?.id, "webrtc-1")
        XCTAssertEqual(status.sessions.first?.transportLabel, "Web /Play")
        XCTAssertEqual(status.sessions.first?.bitrateText, "38.0 Mbps")
        XCTAssertEqual(status.pairedClients.count, 1)

        // Real C++ restart & shutdown response fixtures.
        let restartFixture = """
        {"ok":true,"data":{"restarting":true,"instanceId":"mizar-g2-abcd1234","pid":42420,"generation":2}}
        """.data(using: .utf8)!
        let restart = try ControlSocketClient.decodeEnvelope(restartFixture, as: RestartResult.self)
        XCTAssertTrue(restart.restarting)
        XCTAssertEqual(restart.instanceId, "mizar-g2-abcd1234")
        XCTAssertEqual(restart.pid, 42420)
        XCTAssertEqual(restart.generation, 2)

        let shutdownFixture = """
        {"ok":true,"data":{"shuttingDown":true,"instanceId":"mizar-g2-abcd1234","pid":42420,"generation":2}}
        """.data(using: .utf8)!
        let shutdown = try ControlSocketClient.decodeEnvelope(shutdownFixture, as: ShutdownResult.self)
        XCTAssertTrue(shutdown.shuttingDown)
        XCTAssertEqual(shutdown.pid, 42420)

        // Real C++ structured error fixture.
        let errorFixture = """
        {"ok":false,"error":{"code":"unknown_command","message":"Unknown command: nope"}}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try ControlSocketClient.decodeEnvelope(errorFixture, as: EngineStatusPayload.self)) { err in
            XCTAssertEqual(err as? ControlSocketError, .remoteError(code: "unknown_command", message: "Unknown command: nope"))
        }

        // Legacy-only payload (missing instanceId/pid/generation/readiness/httpReady, using snake_case aliases) must fail explicitly!
        let legacyPayload = """
        {
          "ok": true,
          "data": {
            "version": "0.2.0",
            "hostName": "OldMac",
            "webPort": 47990,
            "credentialsConfigured": false,
            "screenCaptureAllowed": true,
            "activeSessions": 0,
            "runningAppId": 0,
            "local_auth_token_path": "/tmp/legacy/token",
            "sessions": [],
            "pairedClients": []
          }
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try ControlSocketClient.decodeEnvelope(legacyPayload, as: EngineStatusPayload.self)) { err in
            guard case ControlSocketError.contractViolation(let detail) = err else {
                XCTFail("Expected contractViolation for legacy payload, got \(err)")
                return
            }
            XCTAssertTrue(detail.contains("instanceId"), "Expected explicit field error, got: \(detail)")
        }

        // Invalid invariant values (e.g., pid <= 0, invalid readiness enum, missing data when ok=true, string error instead of object) must fail explicitly.
        let badReadiness = """
        {
          "ok": true,
          "data": {
            "instanceId": "mizar-1",
            "pid": 100,
            "generation": 1,
            "version": "0.3.0",
            "hostName": "Studio",
            "webPort": 47990,
            "readiness": "legacy_ok",
            "httpReady": true,
            "localAuthTokenReady": true,
            "localAuthTokenPath": "/tmp/token",
            "credentialsConfigured": true,
            "remoteAccessEnabled": true,
            "screenCaptureAllowed": true,
            "activeSessions": 0,
            "runningAppId": 0,
            "sessions": [],
            "pairedClients": []
          }
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try ControlSocketClient.decodeEnvelope(badReadiness, as: EngineStatusPayload.self)) { err in
            guard case ControlSocketError.contractViolation(let detail) = err else {
                XCTFail("Expected contractViolation, got \(err)")
                return
            }
            XCTAssertTrue(detail.contains("readiness"), "Expected readiness violation, got: \(detail)")
        }

        let legacyStringError = """
        {"ok":false,"error":"plain string error"}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try ControlSocketClient.decodeEnvelope(legacyStringError, as: EngineStatusPayload.self)) { err in
            guard case ControlSocketError.contractViolation = err else {
                XCTFail("Expected contractViolation for legacy string error, got \(err)")
                return
            }
        }

        let missingData = """
        {"ok":true}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try ControlSocketClient.decodeEnvelope(missingData, as: EngineStatusPayload.self)) { err in
            guard case ControlSocketError.contractViolation(let detail) = err else {
                XCTFail("Expected contractViolation for missing data, got \(err)")
                return
            }
            XCTAssertTrue(detail.contains("data"))
        }
    }

    func testLoopbackHostAndTLSChallengeValidation() {
        XCTAssertTrue(LoopbackSecurity.isLoopbackHost("127.0.0.1"))
        XCTAssertTrue(LoopbackSecurity.isLoopbackHost("localhost"))
        XCTAssertTrue(LoopbackSecurity.isLoopbackHost("LOCALHOST"))
        XCTAssertTrue(LoopbackSecurity.isLoopbackHost("::1"))
        XCTAssertTrue(LoopbackSecurity.isLoopbackHost("[::1]"))

        XCTAssertFalse(LoopbackSecurity.isLoopbackHost(""))
        XCTAssertFalse(LoopbackSecurity.isLoopbackHost("127.0.0.2"))
        XCTAssertFalse(LoopbackSecurity.isLoopbackHost("127.0.0.1.evil.com"))
        XCTAssertFalse(LoopbackSecurity.isLoopbackHost("localhost.localdomain"))
        XCTAssertFalse(LoopbackSecurity.isLoopbackHost("192.168.1.50"))
        XCTAssertFalse(LoopbackSecurity.isLoopbackHost("example.com"))

        XCTAssertTrue(LoopbackSecurity.shouldTrustServerChallenge(
            authMethod: NSURLAuthenticationMethodServerTrust,
            host: "127.0.0.1",
            port: 47990,
            expectedPort: 47990
        ))
        XCTAssertTrue(LoopbackSecurity.shouldTrustServerChallenge(
            authMethod: NSURLAuthenticationMethodServerTrust,
            host: "localhost",
            port: 47990,
            expectedPort: 47990
        ))
        XCTAssertFalse(LoopbackSecurity.shouldTrustServerChallenge(
            authMethod: NSURLAuthenticationMethodServerTrust,
            host: "192.168.1.50",
            port: 47990,
            expectedPort: 47990
        ))
        XCTAssertFalse(LoopbackSecurity.shouldTrustServerChallenge(
            authMethod: NSURLAuthenticationMethodServerTrust,
            host: "127.0.0.1",
            port: 48000,
            expectedPort: 47990
        ))
        XCTAssertFalse(LoopbackSecurity.shouldTrustServerChallenge(
            authMethod: NSURLAuthenticationMethodHTTPBasic,
            host: "127.0.0.1",
            port: 47990,
            expectedPort: 47990
        ))
    }

    func testBridgeOriginAndPlayRouteValidation() {
        XCTAssertTrue(LoopbackSecurity.validateBridgeMessageOrigin(
            isMainFrame: true,
            scheme: "https",
            host: "127.0.0.1",
            port: 47990,
            expectedPort: 47990
        ))
        XCTAssertFalse(LoopbackSecurity.validateBridgeMessageOrigin(
            isMainFrame: false,
            scheme: "https",
            host: "127.0.0.1",
            port: 47990,
            expectedPort: 47990
        ))
        XCTAssertFalse(LoopbackSecurity.validateBridgeMessageOrigin(
            isMainFrame: true,
            scheme: "http",
            host: "127.0.0.1",
            port: 47990,
            expectedPort: 47990
        ))
        XCTAssertFalse(LoopbackSecurity.validateBridgeMessageOrigin(
            isMainFrame: true,
            scheme: "https",
            host: "192.168.1.10",
            port: 47990,
            expectedPort: 47990
        ))
        XCTAssertFalse(LoopbackSecurity.validateBridgeMessageOrigin(
            isMainFrame: true,
            scheme: "https",
            host: "127.0.0.1",
            port: 9999,
            expectedPort: 47990
        ))

        XCTAssertTrue(LoopbackSecurity.isPlayRoute(URL(string: "https://127.0.0.1:47990/play")!, expectedPort: 47990))
        XCTAssertTrue(LoopbackSecurity.isPlayRoute(URL(string: "https://localhost:47990/play/")!, expectedPort: 47990))
        XCTAssertFalse(LoopbackSecurity.isPlayRoute(URL(string: "https://127.0.0.1:47990/devices")!, expectedPort: 47990))
        XCTAssertTrue(LoopbackSecurity.isAllowedAdminNavigation(URL(string: "https://127.0.0.1:47990/settings")!, expectedPort: 47990))
        XCTAssertFalse(LoopbackSecurity.isAllowedAdminNavigation(URL(string: "https://example.com/settings")!, expectedPort: 47990))
        XCTAssertFalse(LoopbackSecurity.isAllowedAdminNavigation(URL(string: "https://127.0.0.1:47990/play")!, expectedPort: 47990))

        XCTAssertNotNil(LoopbackSecurity.validatedExternalURL("https://github.com/trimbit/mizar"))
        XCTAssertNil(LoopbackSecurity.validatedExternalURL("javascript:alert(1)"))
        XCTAssertNil(LoopbackSecurity.validatedExternalURL("file:///etc/passwd"))
    }

    func testBridgeRPCValidator() throws {
        let parsed = try BridgeRPCValidator.parseRequest([
            "id": "mizar-1",
            "method": "openPermissionSettings",
            "params": ["kind": "screenRecording"]
        ])
        XCTAssertEqual(parsed.id, "mizar-1")
        XCTAssertEqual(parsed.method, "openPermissionSettings")
        XCTAssertEqual(parsed.params["kind"] as? String, "screenRecording")

        XCTAssertThrowsError(try BridgeRPCValidator.parseRequest([
            "id": "mizar-2",
            "method": "runArbitraryShell"
        ])) { error in
            XCTAssertEqual(error as? BridgeRPCError, .unknownMethod("runArbitraryShell"))
        }

        XCTAssertThrowsError(try BridgeRPCValidator.parseRequest([
            "id": "",
            "method": "getHostState"
        ])) { error in
            XCTAssertEqual(error as? BridgeRPCError, .invalidRequestID)
        }

        XCTAssertThrowsError(try BridgeRPCValidator.parseRequest([
            "id": "mizar-3",
            "method": "pickFile",
            "params": "not-a-dict"
        ])) { error in
            XCTAssertEqual(error as? BridgeRPCError, .invalidParameters("params must be an object"))
        }
    }

    func testBootstrapScriptSecurityInvariants() {
        let token = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let script = MizarBridgeScriptBuilder.buildBootstrapScript(
            webPort: 47990,
            shellVersion: "0.3.0",
            localToken: token
        )
        XCTAssertTrue(script.contains("https://127.0.0.1:"))
        XCTAssertTrue(script.contains("https://localhost:"))
        XCTAssertTrue(script.contains("X-Mizar-Local-Token"))
        XCTAssertTrue(script.contains("resolved.origin !== window.location.origin"))
        XCTAssertTrue(script.contains("resolved.pathname.startsWith(\"/api/\")"))
        XCTAssertFalse(script.contains("localStorage"))
        XCTAssertFalse(script.contains("document.cookie"))
        XCTAssertFalse(script.contains("window.localToken"))
        XCTAssertTrue(script.contains("Object.freeze"))

        // Every RPC method in BridgeRPCValidator.allowedMethods must be exposed by the bootstrap script.
        for method in BridgeRPCValidator.allowedMethods {
            XCTAssertTrue(
                script.contains("call(\"\(method)\""),
                "Bootstrap script must expose allowed RPC method '\(method)'"
            )
        }

        // Response and host-event script builders emit valid JSON and never expose tokens.
        let responseJS = MizarBridgeScriptBuilder.buildBridgeResponseScript(
            id: "mizar-9",
            ok: true,
            result: ["restarting": true],
            error: nil
        )
        XCTAssertTrue(responseJS.contains("mizar:bridge-response"))
        XCTAssertTrue(responseJS.contains("\"restarting\":true"))
        XCTAssertFalse(responseJS.contains(token))

        let eventJS = MizarBridgeScriptBuilder.buildHostEventScript(
            type: "tokenRotated",
            data: ["generation": 2, "coreGeneration": 2, "webPort": 47990]
        )
        XCTAssertTrue(eventJS.contains("mizar:host-event"))
        XCTAssertTrue(eventJS.contains("\"type\":\"tokenRotated\""))
        XCTAssertFalse(eventJS.contains(token))
    }

    func testBridgePayloadDictionariesMatchAdminContract() {
        let perms = PermissionSnapshot(
            screenRecording: true,
            accessibility: false,
            systemAudio: true,
            microphoneGranted: false
        )
        let permsDict = perms.bridgeDictionary(coreScreenCaptureAllowed: true)
        XCTAssertEqual(permsDict["screenRecording"] as? Bool, true)
        XCTAssertEqual(permsDict["accessibility"] as? Bool, false)
        XCTAssertEqual(permsDict["systemAudio"] as? Bool, true)
        XCTAssertEqual(permsDict["microphone"] as? Bool, false)
        XCTAssertEqual(permsDict["coreReady"] as? Bool, false)
        XCTAssertEqual(permsDict["coreCaptureAllowed"] as? Bool, true)

        let endpoint = NetworkEndpoint(interfaceName: "en0", address: "192.168.1.42", kind: .lan)
        let epDict = endpoint.bridgeDictionary(port: 47990, isPrimary: true)
        XCTAssertEqual(epDict["address"] as? String, "192.168.1.42")
        XCTAssertEqual(epDict["kind"] as? String, "lan")
        XCTAssertEqual(epDict["adminUrl"] as? String, "https://192.168.1.42:47990")
        XCTAssertEqual(epDict["playUrl"] as? String, "https://192.168.1.42:47990/play")
        XCTAssertEqual(epDict["isPrimary"] as? Bool, true)
    }

    func testLocalAuthTokenLoaderSecurityChecks() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mizar-token-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let validToken = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
        let validFile = tempDir.appendingPathComponent("local-auth.token")
        try Data((validToken + "\n").utf8).write(to: validFile)
        XCTAssertEqual(chmod(validFile.path, 0o600), 0)

        let loaded = try LocalAuthTokenLoader.loadToken(from: validFile.path)
        XCTAssertEqual(loaded, validToken)

        // Reject world/group-readable permissions
        let insecureFile = tempDir.appendingPathComponent("insecure.token")
        try Data(validToken.utf8).write(to: insecureFile)
        XCTAssertEqual(chmod(insecureFile.path, 0o644), 0)
        XCTAssertThrowsError(try LocalAuthTokenLoader.loadToken(from: insecureFile.path)) { err in
            guard case LocalAuthTokenError.insecurePermissions = err else {
                XCTFail("Expected insecurePermissions, got \(err)")
                return
            }
            XCTAssertFalse(err.localizedDescription.contains(validToken))
        }

        // Reject symlinks even when target is 0600
        let symlinkPath = tempDir.appendingPathComponent("link.token")
        try FileManager.default.createSymbolicLink(at: symlinkPath, withDestinationURL: validFile)
        XCTAssertThrowsError(try LocalAuthTokenLoader.loadToken(from: symlinkPath.path)) { err in
            XCTAssertEqual(err as? LocalAuthTokenError, .symlinkRejected)
        }

        // Reject invalid token format (e.g. too short or whitespace)
        let badFile = tempDir.appendingPathComponent("bad.token")
        try Data("short".utf8).write(to: badFile)
        XCTAssertEqual(chmod(badFile.path, 0o600), 0)
        XCTAssertThrowsError(try LocalAuthTokenLoader.loadToken(from: badFile.path)) { err in
            XCTAssertEqual(err as? LocalAuthTokenError, .invalidTokenFormat)
        }

        // Path resolution prefers reported path > env > default
        XCTAssertEqual(
            LocalAuthTokenLoader.resolveTokenPath(
                reportedPath: "/reported/token",
                environment: ["MIZAR_LOCAL_TOKEN_FILE": "/env/token"],
                homeDirectory: "/Users/alice"
            ),
            "/reported/token"
        )
        XCTAssertEqual(
            LocalAuthTokenLoader.resolveTokenPath(
                reportedPath: nil,
                environment: ["MIZAR_LOCAL_TOKEN_FILE": "/env/token"],
                homeDirectory: "/Users/alice"
            ),
            "/env/token"
        )
        XCTAssertEqual(
            LocalAuthTokenLoader.resolveTokenPath(
                reportedPath: "",
                environment: [:],
                homeDirectory: "/Users/alice"
            ),
            "/Users/alice/Library/Application Support/Mizar/local-auth.token"
        )
    }

    func testRestartBackoffPolicy() {
        let policy = RestartBackoffPolicy(maxRapidRestarts: 3, resetWindowSeconds: 60, baseDelaySeconds: 1.0)
        XCTAssertEqual(policy.delayForAttempt(1), 1.0)
        XCTAssertEqual(policy.delayForAttempt(2), 2.0)
        XCTAssertEqual(policy.delayForAttempt(3), 4.0)
        XCTAssertNil(policy.delayForAttempt(4))
        XCTAssertNil(policy.delayForAttempt(0))
    }

    func testDiagnosticsSanitizesStructuredExportsAndWholeHeaderValues() throws {
        let marker = UUID().uuidString
        let lines = ["Authorization: Bearer \(marker)", "Cookie: session=a; other=\(marker)",
                     "{\"password\": \"two words \(marker)\"}", "turn:user:\(marker)@example.org",
                     "https://host/?access_token=\(marker)", "normal log"]
        let report: [String: Any] = ["logs": lines, "nested": [["apiKey": marker, "clientSecret": marker]]]
        let clean = DiagnosticsExporter.sanitizedJSON(report, localToken: nil)
        let data = try JSONSerialization.data(withJSONObject: clean)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(marker))
        XCTAssertTrue(text.contains("normal log"))
        XCTAssertFalse(DiagnosticsExporter.sanitize("unexpected \(marker)", localToken: marker).contains(marker))
    }

    func testDiagnosticsSanitizerMasksHomeAndSecrets() {
        let raw = "Opening /Users/alice/Library/Application Support/Mizar/mizar.conf token=supersecret123 password: mypass"
        let clean = DiagnosticsExporter.sanitize(raw, homeDirectory: "/Users/alice")
        XCTAssertFalse(clean.contains("/Users/alice"))
        XCTAssertFalse(clean.contains("supersecret123"))
        XCTAssertFalse(clean.contains("mypass"))
        XCTAssertTrue(clean.contains("~/Library/Application Support/Mizar/mizar.conf"))
        XCTAssertTrue(clean.contains("<REDACTED>"))
    }
}
