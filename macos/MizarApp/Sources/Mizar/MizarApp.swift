import AppKit
import Darwin
import MizarCore
import SwiftUI

enum MizarWindowID {
    static let console = "console"
    static let onboarding = "onboarding"
    static let qrCode = "qrcode"
    static let pairing = "pairing"
}

final class MizarAppDelegate: NSObject, NSApplicationDelegate {
    static let reopenNotification = Notification.Name("io.github.trimbit.mizar.reopen")
    var onReopenRequested: (() -> Void)?
    var onWillTerminate: (() -> Void)?

    private var signalSources: [DispatchSourceSignal] = []
    private var didRunTermination = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            let others = running.filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                DistributedNotificationCenter.default().post(
                    name: Self.reopenNotification,
                    object: bundleID
                )
                NSApp.terminate(nil)
                return
            }

            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(handleExternalReopen),
                name: Self.reopenNotification,
                object: bundleID
            )
        }

        installTerminationSignalHandlers()
        NSApp.setActivationPolicy(.accessory)
    }

    private func installTerminationSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.runWillTerminateOnce()
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func runWillTerminateOnce() {
        guard !didRunTermination else { return }
        didRunTermination = true
        onWillTerminate?()
    }

    @objc private func handleExternalReopen() {
        DispatchQueue.main.async { [weak self] in
            self?.onReopenRequested?()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        onReopenRequested?()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        runWillTerminateOnce()
    }
}

@main
struct MizarApp: App {
    @NSApplicationDelegateAdaptor(MizarAppDelegate.self) private var appDelegate
    @StateObject private var engine = EngineController()
    @Environment(\.openWindow) private var openWindow
    @AppStorage("mizar.suppressAutoOnboarding") private var suppressAutoOnboarding = false
    @State private var didBoot = false

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                engine: engine,
                openOnboarding: { openManagedWindow(MizarWindowID.onboarding) },
                openConsole: { openManagedWindow(MizarWindowID.console) },
                openQRCode: { openManagedWindow(MizarWindowID.qrCode) },
                openPairing: { openManagedWindow(MizarWindowID.pairing) }
            )
            .onAppear {
                bootstrapIfNeeded()
            }
        } label: {
            MenuBarStatusIcon(
                lifecycle: engine.lifecycle,
                permissionsReady: engine.permissions.coreReady
            )
            .onAppear {
                bootstrapIfNeeded()
            }
        }
        .menuBarExtraStyle(.window)

        Window("Mizar", id: MizarWindowID.console) {
            ConsoleWindowView(
                engine: engine,
                openQRCode: { openManagedWindow(MizarWindowID.qrCode) },
                openPairing: { openManagedWindow(MizarWindowID.pairing) }
            )
        }
        .defaultSize(width: 1080, height: 720)
        .defaultPosition(.center)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: true))
        .commands {
            TextEditingCommands()
            CommandGroup(after: .toolbar) {
                Button("重新加载控制台") {
                    NotificationCenter.default.post(name: .mizarReloadConsole, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("打开控制台") {
                    openManagedWindow(MizarWindowID.console)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        Window("权限引导", id: MizarWindowID.onboarding) {
            OnboardingView(
                engine: engine,
                onOpenConsole: { openManagedWindow(MizarWindowID.console) }
            )
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("连接二维码", id: MizarWindowID.qrCode) {
            QRCodeView(engine: engine)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("配对新设备", id: MizarWindowID.pairing) {
            PinPairingView(engine: engine)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }

    private func bootstrapIfNeeded() {
        guard !didBoot else { return }
        didBoot = true

        appDelegate.onReopenRequested = {
            openManagedWindow(MizarWindowID.console)
        }
        appDelegate.onWillTerminate = {
            engine.stopSynchronouslyForAppExit()
        }

        engine.start()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            engine.refreshLocalEnvironment()
            if !suppressAutoOnboarding && engine.needsNativePermissionOnboarding {
                openManagedWindow(MizarWindowID.onboarding)
            }
        }
    }

    private func openManagedWindow(_ id: String) {
        NSApp.activate(ignoringOtherApps: true)
        if id == MizarWindowID.console,
           let existing = NSApp.windows.first(where: { $0.title == "Mizar" && $0.canBecomeMain }) {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        openWindow(id: id)
    }
}

private struct MenuBarStatusIcon: View {
    let lifecycle: EngineLifecycleState
    let permissionsReady: Bool

    var body: some View {
        let symbolName: String = {
            if !permissionsReady {
                return "exclamationmark.triangle"
            }
            switch lifecycle {
            case .streaming:
                return "sparkles"
            case .running, .starting, .stopped, .error:
                return "sparkle"
            }
        }()

        Image(systemName: symbolName)
            .symbolRenderingMode(.hierarchical)
            .accessibilityLabel("Mizar")
    }
}
