import AppKit
import MizarCore
import SwiftUI

extension Notification.Name {
    static let mizarReloadConsole = Notification.Name("io.github.trimbit.mizar.reloadConsole")
}

struct ConsoleWindowView: View {
    @ObservedObject var engine: EngineController
    let openQRCode: () -> Void
    let openPairing: () -> Void

    @State private var webLoadError: String?
    @State private var webLoaded = false
    @State private var showLogsSheet = false
    @State private var reloadTrigger = 0
    @State private var pageTarget: ConsolePageTarget?

    private var nextPageTarget: ConsolePageTarget? {
        ConsolePageTarget.next(
            current: pageTarget,
            lifecycle: engine.lifecycle,
            tokenReady: engine.tokenReady,
            webPort: engine.webPort,
            tokenGeneration: engine.tokenGeneration
        )
    }

    private var surface: ConsoleSurface {
        ConsoleSurface.resolve(
            lifecycle: engine.lifecycle,
            pageLoaded: webLoaded && webLoadError == nil && pageTarget == nextPageTarget
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Once created, the web view stays for the life of the window: removing it loses unsaved edits.
            if let pageTarget {
                MizarWKWebView(
                    engine: engine,
                    webPort: pageTarget.webPort,
                    tokenGeneration: pageTarget.tokenGeneration,
                    reloadTrigger: reloadTrigger,
                    isCovered: surface == .fallback,
                    openQRCode: openQRCode,
                    onLoadStarted: {
                        webLoadError = nil
                    },
                    onLoadFinished: {
                        webLoaded = true
                        webLoadError = nil
                    },
                    onLoadFailed: { message in
                        webLoaded = false
                        webLoadError = message
                    }
                )
                .opacity(surface == .fallback ? 0 : 1)
                .allowsHitTesting(surface != .fallback)
                .accessibilityHidden(surface == .fallback)
            }

            switch surface {
            case .page:
                EmptyView()
            case .pageWithNotice(let detail):
                degradedNotice(detail)
                    .transition(.move(edge: .top).combined(with: .opacity))
            case .fallback:
                fallbackOverlay
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: surface)
        .frame(minWidth: 600, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: .mizarReloadConsole)) { _ in
            triggerRetry()
        }
        .onChange(of: nextPageTarget, initial: true) { _, next in
            guard let next, next != pageTarget else { return }
            // A new port or token always loads a new page.
            pageTarget = next
            webLoaded = false
            webLoadError = nil
        }
        .onChange(of: engine.lifecycle.isReady) { _, ready in
            // The page failed to load while the core was away. It is back, so try again.
            if ready && webLoadError != nil {
                reloadPage()
            }
        }
        .sheet(isPresented: $showLogsSheet) {
            ConsoleLogsSheet(engine: engine)
        }
    }

    /// While the core is away its own state explains the problem better than the failed page load.
    private var visibleLoadError: String? {
        engine.lifecycle.isReady ? webLoadError : nil
    }

    private func degradedNotice(_ detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(engine.consecutivePollFailures > 0
                ? MizarStrings.text("Lost contact with the core. Reconnecting…")
                : detail)
                .lineLimit(1)
                .truncationMode(.tail)
            Button(MizarStrings.text("Reconnect")) {
                engine.pollNow()
            }
            .buttonStyle(.link)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(.separator))
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .help(detail)
    }

    @ViewBuilder
    private var fallbackOverlay: some View {
        let isError = {
            if visibleLoadError != nil { return true }
            switch engine.lifecycle {
            case .error, .degraded, .unresponsive:
                return true
            default:
                break
            }
            if engine.lifecycle.isActive && engine.tokenLoadError != nil && !engine.tokenReady { return true }
            return false
        }()

        VStack(spacing: 18) {
            MizarMark(size: 64)
                .overlay(alignment: .bottomTrailing) {
                    if isError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .symbolRenderingMode(.multicolor)
                            .offset(x: 7, y: 5)
                    }
                }

            VStack(spacing: 6) {
                Text(fallbackTitle)
                    .font(.title2.weight(.semibold))
                Text(fallbackSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            if !isError && engine.lifecycle.isActive {
                ProgressView()
                    .controlSize(.regular)
                    .padding(.top, 2)
            }

            if !engine.permissions.coreReady {
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.orange)
                    Text(MizarStrings.text("Grant Screen Recording and Accessibility access to enable all streaming features."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 10) {
                if case .stopped = engine.lifecycle {
                    Button(MizarStrings.text("Start Core")) {
                        engine.start()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button(MizarStrings.text("Reconnect")) {
                        triggerRetry()
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button(MizarStrings.text("Restart Core")) {
                    engine.restart()
                }
                .buttonStyle(.bordered)

                Button(MizarStrings.text("System Permissions")) {
                    if !engine.permissions.screenRecording {
                        PermissionManager.openScreenRecordingSettings()
                    } else if !engine.permissions.accessibility {
                        PermissionManager.openAccessibilitySettings()
                    } else {
                        PermissionManager.openScreenRecordingSettings()
                    }
                }
                .buttonStyle(.bordered)

                Button(MizarStrings.text("View Logs")) {
                    showLogsSheet = true
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)

            if engine.lifecycle.isActive {
                HStack(spacing: 14) {
                    Button(MizarStrings.text("Pair with PIN")) {
                        openPairing()
                    }
                    .buttonStyle(.link)
                    Button(MizarStrings.text("Connection QR Code")) {
                        openQRCode()
                    }
                    .buttonStyle(.link)
                }
                .font(.caption)
                .padding(.top, 4)
            }
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var fallbackTitle: String {
        if visibleLoadError != nil {
            return MizarStrings.text("Couldn’t load the console")
        }
        switch engine.lifecycle {
        case .stopped:
            return MizarStrings.text("Mizar Core is stopped")
        case .error:
            return MizarStrings.text("Mizar Core encountered an error")
        case .degraded:
            return MizarStrings.text("Some Mizar features are unavailable")
        case .unresponsive:
            return MizarStrings.text("Mizar Core isn’t responding")
        case .starting:
            return MizarStrings.text("Starting Mizar Console…")
        case .running, .streaming:
            if engine.tokenLoadError != nil && !engine.tokenReady {
                return MizarStrings.text("Couldn’t read the local authentication token")
            }
            return MizarStrings.text("Connecting securely…")
        }
    }

    private var fallbackSubtitle: String {
        if let err = visibleLoadError {
            return err
        }
        if let detail = engine.lifecycle.detailMessage {
            return detail
        }
        if let tokenErr = engine.tokenLoadError, !engine.tokenReady {
            return tokenErr
        }
        if let lastErr = engine.lastError {
            return lastErr
        }
        switch engine.lifecycle {
        case .stopped:
            return MizarStrings.text("Click Start Core to start streaming services.")
        case .starting:
            return MizarStrings.text("Setting up video capture, network listeners, and local authentication…")
        case .running, .streaming:
            return MizarStrings.text("Loading https://127.0.0.1:%@/", "\(engine.webPort)")
        case .degraded:
            return MizarStrings.text("Connected to the core. Some features are still unavailable. Try reconnecting or check the logs.")
        case .unresponsive:
            return MizarStrings.text("The core missed a health check. Reconnect or restart the core.")
        case .error:
            return MizarStrings.text("Check the logs or restart the core.")
        }
    }

    private func triggerRetry() {
        if !engine.lifecycle.isActive {
            engine.start()
            return
        }
        // The console only opens on a ready core, so ask the core again until it is. This also reloads a missing token.
        if !engine.lifecycle.isReady || !engine.tokenReady {
            engine.pollNow()
            return
        }
        reloadPage()
    }

    private func reloadPage() {
        webLoadError = nil
        webLoaded = false
        reloadTrigger += 1
    }
}

private struct ConsoleLogsSheet: View {
    @ObservedObject var engine: EngineController
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MizarStrings.text("Mizar Core Live Logs"))
                        .font(.headline)
                    Text(MizarStrings.text("Diagnostics hide your home folder path and sensitive fields."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(copied ? MizarStrings.text("Diagnostics copied") : MizarStrings.text("Copy Diagnostics")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(engine.buildDiagnosticReport(), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copied = false
                    }
                }
                .buttonStyle(.bordered)
                Button(MizarStrings.text("Close")) { dismiss() }
                    .buttonStyle(.borderedProminent)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(engine.recentLogs.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
        }
        .padding(18)
        .frame(width: 700, height: 420)
    }
}
