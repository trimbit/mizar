import AppKit
import MizarCore
import SwiftUI

enum MizarWindowID {
    static let onboarding = "onboarding"
    static let settings = "settings"
    static let qrCode = "qrcode"
    static let pairing = "pairing"
}

final class MizarAppDelegate: NSObject, NSApplicationDelegate {
    static let reopenNotification = Notification.Name("io.github.trimbit.mizar.reopen")
    var onReopenRequested: (() -> Void)?
    var onWillTerminate: (() -> Void)?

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

        NSApp.setActivationPolicy(.accessory)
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
        onWillTerminate?()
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
                openSettings: { openManagedWindow(MizarWindowID.settings) },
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

        Window("欢迎使用 Mizar", id: MizarWindowID.onboarding) {
            OnboardingView(
                engine: engine,
                onOpenSettings: { openManagedWindow(MizarWindowID.settings) }
            )
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Mizar 控制台", id: MizarWindowID.settings) {
            SettingsView(
                engine: engine,
                openPairing: { openManagedWindow(MizarWindowID.pairing) },
                openQRCode: { openManagedWindow(MizarWindowID.qrCode) }
            )
        }
        .defaultSize(width: 680, height: 500)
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
            openManagedWindow(engine.needsOnboarding ? MizarWindowID.onboarding : MizarWindowID.settings)
        }
        appDelegate.onWillTerminate = {
            engine.stopSynchronouslyForAppExit()
        }

        engine.start()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            engine.refreshLocalEnvironment()
            if !suppressAutoOnboarding && engine.needsOnboarding {
                openManagedWindow(MizarWindowID.onboarding)
            }
        }
    }

    private func openManagedWindow(_ id: String) {
        NSApp.activate(ignoringOtherApps: true)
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
            case .running, .starting:
                return "sparkle"
            case .stopped, .error:
                return "sparkle"
            }
        }()

        Image(systemName: symbolName)
            .symbolRenderingMode(.hierarchical)
            .accessibilityLabel("Mizar")
    }
}
