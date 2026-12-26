import XCTest
@testable import MizarCore

final class HostActivityTests: XCTestCase {
    func testOnlyNewEventsAreDeliveredAndUnrelatedPollsDoNotRepeatNotices() {
        var activity = HostActivity()
        let old = PairedClientInfo(uuid: "old", name: "Old")
        let new = PairedClientInfo(uuid: "new", name: "Mac")
        let start = StreamEvent(sequence: 1, sessionId: "a", kind: "started")
        let end = StreamEvent(sequence: 2, sessionId: "a", kind: "timeout")
        let first = EngineStatusPayload(pairedClients: [old], pairingPending: true)
        XCTAssertEqual(activity.consume(first), [.pairingRequested])
        XCTAssertTrue(activity.consume(first).isEmpty)
        let session = ActiveSessionInfo(id: "a", clientName: "Mac", appName: "Desktop", address: "",
                                        transport: "moonlight", width: 1920, height: 1080, fps: 60, scale: 1, bitrateKbps: 5000)
        let online = EngineStatusPayload(activeSessions: 1, sessions: [session], pairedClients: [new, old], streamEvents: [start])
        XCTAssertEqual(activity.consume(online), [.paired("Mac"), .started("Mac")])
        XCTAssertTrue(activity.consume(online).isEmpty)
        let offline = EngineStatusPayload(pairedClients: [new], streamEvents: [start, end])
        XCTAssertEqual(activity.consume(offline), [.interrupted("Mac")])
        XCTAssertTrue(activity.consume(offline).isEmpty)
        let relaunched = EngineStatusPayload(instanceId: "next", pairedClients: [old], streamEvents: [start])
        XCTAssertTrue(activity.consume(relaunched).isEmpty)
    }

    func testShortSessionsAndIntentionalDisconnectsAreNotReportedAsInterruptions() {
        var activity = HostActivity()
        XCTAssertTrue(activity.consume(EngineStatusPayload()).isEmpty)
        let poll = EngineStatusPayload(streamEvents: [
            StreamEvent(sequence: 1, sessionId: "short", kind: "started"),
            StreamEvent(sequence: 2, sessionId: "short", kind: "administrator"),
        ])
        XCTAssertEqual(activity.consume(poll), [.started(""), .ended("")])
        XCTAssertTrue(activity.consume(poll).isEmpty)
    }

    func testARequestThatExpiredDoesNotHideTheNextOne() {
        var activity = HostActivity()
        XCTAssertEqual(activity.consume(EngineStatusPayload(pairingPending: true)), [.pairingRequested])
        XCTAssertTrue(activity.consume(EngineStatusPayload(pairingPending: false)).isEmpty)
        XCTAssertEqual(activity.consume(EngineStatusPayload(pairingPending: true)), [.pairingRequested])
    }

    func testMenuSymbolsDistinguishStoppedStreamingIdlePermissionsAndPairing() {
        let states: [EngineLifecycleState] = [.running, .streaming(1), .stopped]
        var icons = states.map { $0.menuSymbol(permissionsReady: true, pairingPending: false) }
        icons.append(EngineLifecycleState.running.menuSymbol(permissionsReady: false, pairingPending: false))
        icons.append(EngineLifecycleState.running.menuSymbol(permissionsReady: true, pairingPending: true))
        XCTAssertEqual(Set(icons).count, icons.count)
    }
}
