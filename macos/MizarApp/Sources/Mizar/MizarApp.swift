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
    private var windowObservers: [NSObjectProtocol] = []
    private var pendingPolicySyncWorkItem: DispatchWorkItem?
    private var windowPresentationGraceUntil: Date = .distantPast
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
        installWindowLifecycleObservers()
        NSApp.setActivationPolicy(.accessory)
    }

    static func isManagedAppWindow(_ window: NSWindow) -> Bool {
        if window is NSPanel {
            return false
        }
        let className = NSStringFromClass(type(of: window))
        if className.contains("StatusBar") || className.contains("MenuBarExtra") {
            return false
        }
        return window.level == .normal
            && window.styleMask.contains(.titled)
            && window.canBecomeMain
    }

    func prepareForWindowPresentation() {
        windowPresentationGraceUntil = Date().addingTimeInterval(0.4)
        ensureRegularActivationPolicy()
        scheduleActivationPolicySync(delay: 0.45)
    }

    func ensureRegularActivationPolicy() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func scheduleActivationPolicySync(excluding closingWindow: NSWindow? = nil, delay: TimeInterval = 0) {
        pendingPolicySyncWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self, weak closingWindow] in
            self?.syncActivationPolicy(excluding: closingWindow)
        }
        pendingPolicySyncWorkItem = workItem
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        } else {
            DispatchQueue.main.async(execute: workItem)
        }
    }

    private func installWindowLifecycleObservers() {
        let center = NotificationCenter.default
        let showNames: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didDeminiaturizeNotification,
        ]
        for name in showNames {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let window = note.object as? NSWindow, Self.isManagedAppWindow(window) else {
                    return
                }
                self?.ensureRegularActivationPolicy()
            }
            windowObservers.append(observer)
        }

        let closeObserver = center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow, Self.isManagedAppWindow(window) else {
                return
            }
            self?.scheduleActivationPolicySync(excluding: window)
        }
        windowObservers.append(closeObserver)
    }

    private func syncActivationPolicy(excluding closingWindow: NSWindow? = nil) {
        let hasActiveManagedWindow = NSApp.windows.contains { window in
            guard window !== closingWindow, Self.isManagedAppWindow(window) else {
                return false
            }
            return window.isVisible || window.isMiniaturized
        }

        if hasActiveManagedWindow {
            ensureRegularActivationPolicy()
            return
        }

        let remainingGrace = windowPresentationGraceUntil.timeIntervalSinceNow
        if remainingGrace > 0 {
            scheduleActivationPolicySync(delay: remainingGrace + 0.05)
            return
        }

        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let miniaturized = sender.windows.first(where: { Self.isManagedAppWindow($0) && $0.isMiniaturized }) {
                prepareForWindowPresentation()
                miniaturized.deminiaturize(nil)
                miniaturized.makeKeyAndOrderFront(nil)
                sender.activate(ignoringOtherApps: true)
            } else {
                onReopenRequested?()
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        pendingPolicySyncWorkItem?.cancel()
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
        runWillTerminateOnce()
    }
}

@main
struct MizarApp: App {
    @NSApplicationDelegateAdaptor(MizarAppDelegate.self) private var appDelegate
    @StateObject private var engine = EngineController()
    @StateObject private var notifications = HostNotifications()
    @Environment(\.openWindow) private var openWindow
    @AppStorage("mizar.suppressAutoOnboarding") private var suppressAutoOnboarding = false
    @State private var didBoot = false

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                engine: engine,
                notifications: notifications,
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
                permissionsReady: engine.permissions.coreReady,
                pairingPending: engine.status?.pairingPending == true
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
            .onDisappear {
                appDelegate.scheduleActivationPolicySync()
            }
        }
        .defaultSize(width: 1080, height: 720)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: true))
        .commands {
            TextEditingCommands()
            CommandGroup(after: .toolbar) {
                Button(MizarStrings.text("Reload Console")) {
                    NotificationCenter.default.post(name: .mizarReloadConsole, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)

                Button(MizarStrings.text("Open Console")) {
                    openManagedWindow(MizarWindowID.console)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        Window(MizarStrings.text("Permission Setup"), id: MizarWindowID.onboarding) {
            OnboardingView(
                engine: engine,
                onOpenConsole: { openManagedWindow(MizarWindowID.console) }
            )
            .onDisappear {
                appDelegate.scheduleActivationPolicySync()
            }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(MizarStrings.text("Connection QR Code"), id: MizarWindowID.qrCode) {
            QRCodeView(engine: engine)
                .onDisappear {
                    appDelegate.scheduleActivationPolicySync()
                }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(MizarStrings.text("Pair New Device"), id: MizarWindowID.pairing) {
            PinPairingView(engine: engine)
                .onDisappear {
                    appDelegate.scheduleActivationPolicySync()
                }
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

        engine.onHostNotice = { [weak notifications] notice in
            notifications?.deliver(notice)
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
        appDelegate.prepareForWindowPresentation()
        if id == MizarWindowID.console,
           let existing = NSApp.windows.first(where: {
               MizarAppDelegate.isManagedAppWindow($0)
                   && $0.title == "Mizar"
                   && ($0.isVisible || $0.isMiniaturized)
           }) {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        openWindow(id: id)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

private struct MenuBarStatusIcon: View {
    let lifecycle: EngineLifecycleState
    let permissionsReady: Bool
    let pairingPending: Bool

    var body: some View {
        let symbolName = lifecycle.menuSymbol(permissionsReady: permissionsReady, pairingPending: pairingPending)
        Image(systemName: symbolName)
            .symbolRenderingMode(.hierarchical)
            .accessibilityLabel("Mizar · \(lifecycle.label)")
            .help(pairingPending ? MizarStrings.text("Pairing requested") : lifecycle.label)
    }
}
