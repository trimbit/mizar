import Foundation

/// The address and token the console page was loaded with. The page is reloaded only when one of them changes.
public struct ConsolePageTarget: Equatable, Sendable {
    public let webPort: Int
    public let tokenGeneration: Int

    public init(webPort: Int, tokenGeneration: Int) {
        self.webPort = webPort
        self.tokenGeneration = tokenGeneration
    }

    /// Keeps the current target until the core is ready again. A core that is down or restarting reports
    /// no port, and following that fallback value would throw away a page that is still good.
    public static func next(
        current: ConsolePageTarget?,
        lifecycle: EngineLifecycleState,
        tokenReady: Bool,
        webPort: Int,
        tokenGeneration: Int
    ) -> ConsolePageTarget? {
        guard lifecycle.isReady, tokenReady else { return current }
        return ConsolePageTarget(webPort: webPort, tokenGeneration: tokenGeneration)
    }
}

/// What the console window shows. The web page holds unsaved edits, so it is covered at most, never removed.
public enum ConsoleSurface: Equatable, Sendable {
    case page
    /// The page stays usable under a thin notice. One dropped health check or event stream ends up here.
    case pageWithNotice(String)
    case fallback

    public static func resolve(lifecycle: EngineLifecycleState, pageLoaded: Bool) -> ConsoleSurface {
        guard pageLoaded else { return .fallback }
        switch lifecycle {
        case .running, .streaming:
            return .page
        case .degraded(let detail):
            return .pageWithNotice(detail)
        case .stopped, .starting, .unresponsive, .error:
            return .fallback
        }
    }
}
