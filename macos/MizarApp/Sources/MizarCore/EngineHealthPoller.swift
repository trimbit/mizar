import Foundation

/// Owns the cadence and the single in-flight IPC request. Only the controller
/// decides how a response affects the published lifecycle.
@MainActor
final class EngineHealthPoller {
    private var timer: Timer?
    private var inFlight: UInt64?
    private(set) var interval: TimeInterval = 0

    func schedule(interval: TimeInterval, tick: @escaping @MainActor () -> Void) {
        timer?.invalidate()
        self.interval = interval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard self?.timer === timer else {
                    timer.invalidate()
                    return
                }
                tick()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        inFlight = nil
    }

    func fetch(
        client: ControlTransport,
        generation: UInt64,
        completion: @escaping @MainActor (Result<EngineStatusPayload, Error>) -> Void
    ) {
        guard inFlight != generation else { return }
        inFlight = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try client.fetchStatus() }
            Task { @MainActor [weak self] in
                guard let self, self.inFlight == generation else { return }
                self.inFlight = nil
                completion(result)
            }
        }
    }
}
