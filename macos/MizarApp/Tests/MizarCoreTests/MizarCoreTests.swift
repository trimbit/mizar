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

    func testEngineStatusDecodingLegacyAndExtendedFields() throws {
        let json = """
        {
          "ok": true,
          "data": {
            "version": "0.3.0",
            "hostName": "Studio-M4",
            "webPort": 47990,
            "credentialsConfigured": true,
            "screenCaptureAllowed": true,
            "activeSessions": 1,
            "runningAppId": 1,
            "local_auth_token_path": "/tmp/mizar-test/local-auth.token",
            "active_sessions": [
              {
                "id": "sess-1",
                "type": "webrtc",
                "clientName": "iPad Pro",
                "appName": "Desktop",
                "width": 2560,
                "height": 1600,
                "fps": 120,
                "startedAt": "2026-12-20T18:00:00Z"
              }
            ],
            "sessions": [
              {
                "clientName": "Legacy Client",
                "address": "192.168.1.88",
                "transport": "moonlight",
                "width": 1920,
                "height": 1080,
                "fps": 60,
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

        let decoded = try JSONDecoder().decode(ControlResponse<EngineStatusPayload>.self, from: json)
        XCTAssertTrue(decoded.ok)
        XCTAssertEqual(decoded.data?.hostName, "Studio-M4")
        XCTAssertEqual(decoded.data?.localAuthTokenPath, "/tmp/mizar-test/local-auth.token")
        XCTAssertEqual(decoded.data?.sessions.first?.id, "sess-1")
        XCTAssertEqual(decoded.data?.sessions.first?.transportLabel, "Web /Play")
        XCTAssertEqual(decoded.data?.pairedClients.count, 1)

        // Legacy payload without local_auth_token_path or active_sessions still decodes cleanly
        let legacyJSON = """
        {
          "ok": true,
          "data": {
            "version": "0.2.0",
            "hostName": "MacBook",
            "webPort": 47990,
            "credentialsConfigured": false,
            "screenCaptureAllowed": true,
            "activeSessions": 1,
            "runningAppId": 0,
            "sessions": [
              {
                "clientName": "iPhone",
                "address": "192.168.1.20",
                "transport": "moonlight",
                "width": 2560,
                "height": 1600,
                "fps": 120,
                "scale": 1.5,
                "bitrateKbps": 38000
              }
            ],
            "pairedClients": []
          }
        }
        """.data(using: .utf8)!

        let legacy = try JSONDecoder().decode(ControlResponse<EngineStatusPayload>.self, from: legacyJSON)
        XCTAssertTrue(legacy.ok)
        XCTAssertNil(legacy.data?.localAuthTokenPath)
        XCTAssertEqual(legacy.data?.sessions.first?.bitrateText, "38.0 Mbps")
        XCTAssertEqual(legacy.data?.sessions.first?.transportLabel, "Moonlight")

        // Standard camelCase localAuthTokenPath (per #10)
        let camelJSON = """
        {
          "ok": true,
          "data": {
            "version": "0.3.0",
            "hostName": "Mini-M4",
            "webPort": 47990,
            "credentialsConfigured": true,
            "screenCaptureAllowed": true,
            "activeSessions": 0,
            "runningAppId": 0,
            "sessions": [],
            "pairedClients": [],
            "localAuthTokenPath": "/tmp/mizar-camel/local-auth.token"
          }
        }
        """.data(using: .utf8)!
        let camel = try JSONDecoder().decode(ControlResponse<EngineStatusPayload>.self, from: camelJSON)
        XCTAssertTrue(camel.ok)
        XCTAssertEqual(camel.data?.localAuthTokenPath, "/tmp/mizar-camel/local-auth.token")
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
