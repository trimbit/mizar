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

    func testEngineStatusDecoding() throws {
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
            "sessions": [
              {
                "clientName": "iPad Pro",
                "address": "192.168.1.88",
                "transport": "moonlight",
                "width": 2560,
                "height": 1600,
                "fps": 120,
                "scale": 1.5,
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
        XCTAssertEqual(decoded.data?.sessions.first?.bitrateText, "38.0 Mbps")
        XCTAssertEqual(decoded.data?.sessions.first?.transportLabel, "Moonlight")
        XCTAssertEqual(decoded.data?.pairedClients.count, 1)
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
        let raw = "Opening /Users/alice/.config/sunshine/sunshine.conf token=supersecret123 password: mypass"
        let clean = DiagnosticsExporter.sanitize(raw, homeDirectory: "/Users/alice")
        XCTAssertFalse(clean.contains("/Users/alice"))
        XCTAssertFalse(clean.contains("supersecret123"))
        XCTAssertFalse(clean.contains("mypass"))
        XCTAssertTrue(clean.contains("~/.config/sunshine/sunshine.conf"))
        XCTAssertTrue(clean.contains("<REDACTED>"))
    }
}
