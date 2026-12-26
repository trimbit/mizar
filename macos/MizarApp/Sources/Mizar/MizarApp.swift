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

@main
enum MizarApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = MizarAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class MizarAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let reopenNotification = Notification.Name("io.github.trimbit.mizar.reopen")
    private static let suppressAutoOnboardingKey = "mizar.suppressAutoOnboarding"

    private let engine = EngineController()
    private let notifications = HostNotifications()
    private var statusBarController: StatusBarController?
    private var managedWindows: [String: NSWindow] = [:]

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
        installMainMenu()
        NSApp.setActivationPolicy(.accessory)

        statusBarController = StatusBarController(
            engine: engine,
            notifications: notifications,
            openOnboarding: { [weak self] in self?.openManagedWindow(MizarWindowID.onboarding) },
            openConsole: { [weak self] in self?.openManagedWindow(MizarWindowID.console) },
            openQRCode: { [weak self] in self?.openManagedWindow(MizarWindowID.qrCode) },
            openPairing: { [weak self] in self?.openManagedWindow(MizarWindowID.pairing) }
        )

        engine.onHostNotice = { [weak notifications] notice in
            notifications?.deliver(notice)
        }
        engine.start()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            let suppress = UserDefaults.standard.bool(forKey: Self.suppressAutoOnboardingKey)
            if !suppress && self.engine.needsNativePermissionOnboarding {
                self.openManagedWindow(MizarWindowID.onboarding)
            }
        }
    }

    static func isManagedAppWindow(_ window: NSWindow) -> Bool {
        if window is NSPanel {
            return false
        }
        let className = NSStringFromClass(type(of: window))
        if className.contains("StatusBar") || className.contains("MenuBarExtra") || className.contains("Popover") {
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
            Task { @MainActor [weak self, weak closingWindow] in
                self?.syncActivationPolicy(excluding: closingWindow)
            }
        }
        pendingPolicySyncWorkItem = workItem
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        } else {
            DispatchQueue.main.async(execute: workItem)
        }
    }

    func openManagedWindow(_ id: String) {
        statusBarController?.closePopover()
        prepareForWindowPresentation()

        if let existing = managedWindows[id] {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if id == MizarWindowID.console {
                engine.setUIVisible(true, source: .consoleWindow)
            }
            return
        }

        let window = makeManagedWindow(id: id)
        window.identifier = NSUserInterfaceItemIdentifier(id)
        window.delegate = self
        window.isReleasedWhenClosed = false
        managedWindows[id] = window

        if id == MizarWindowID.console {
            engine.setUIVisible(true, source: .consoleWindow)
        } else if id == MizarWindowID.onboarding {
            engine.setPermissionUIVisible(true)
        }

        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func makeManagedWindow(id: String) -> NSWindow {
        switch id {
        case MizarWindowID.console:
            let view = ConsoleWindowView(
                engine: engine,
                openQRCode: { [weak self] in self?.openManagedWindow(MizarWindowID.qrCode) },
                openPairing: { [weak self] in self?.openManagedWindow(MizarWindowID.pairing) }
            )
            let hosting = NSHostingController(rootView: view)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Mizar"
            window.contentMinSize = NSSize(width: 600, height: 480)
            window.toolbarStyle = .unifiedCompact
            window.contentViewController = hosting
            // Setting the controller shrinks the window to the smallest size its view allows.
            window.setContentSize(NSSize(width: 1080, height: 720))
            return window

        case MizarWindowID.onboarding:
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 340),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            let view = OnboardingView(
                engine: engine,
                onOpenConsole: { [weak self] in self?.openManagedWindow(MizarWindowID.console) },
                onDismiss: { [weak window] in window?.close() }
            )
            let hosting = NSHostingController(rootView: view)
            hosting.sizingOptions = .preferredContentSize
            window.title = MizarStrings.text("Permission Setup")
            window.contentViewController = hosting
            return window

        case MizarWindowID.qrCode:
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            let hosting = NSHostingController(rootView: QRCodeView(engine: engine))
            hosting.sizingOptions = .preferredContentSize
            window.title = MizarStrings.text("Connection QR Code")
            window.contentViewController = hosting
            return window

        case MizarWindowID.pairing:
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 240),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            let view = PinPairingView(
                engine: engine,
                onDismiss: { [weak window] in window?.close() }
            )
            let hosting = NSHostingController(rootView: view)
            hosting.sizingOptions = .preferredContentSize
            window.title = MizarStrings.text("Pair New Device")
            window.contentViewController = hosting
            return window

        default:
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Mizar"
            return window
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let id = window.identifier?.rawValue {
            if managedWindows[id] === window {
                managedWindows.removeValue(forKey: id)
            }
            if id == MizarWindowID.console {
                engine.setUIVisible(false, source: .consoleWindow)
            } else if id == MizarWindowID.onboarding {
                engine.setPermissionUIVisible(false)
            }
        }
        window.contentViewController = nil
        scheduleActivationPolicySync(excluding: window)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window.identifier?.rawValue == MizarWindowID.console else { return }
        engine.setUIVisible(false, source: .consoleWindow)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window.identifier?.rawValue == MizarWindowID.console {
            engine.setUIVisible(true, source: .consoleWindow)
        }
        ensureRegularActivationPolicy()
    }

    // MARK: - Main Menu & Commands

    private func installMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Mizar")
        appMenu.addItem(
            withTitle: MizarStrings.text("Open Console"),
            action: #selector(menuOpenConsole),
            keyEquivalent: ","
        ).target = self
        appMenu.addItem(
            withTitle: MizarStrings.text("Reload Console"),
            action: #selector(menuReloadConsole),
            keyEquivalent: "r"
        ).target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: MizarStrings.text("Quit Mizar"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (enables standard Cmd+C/V/X/A/Z in PinPairingView and WKWebView)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func menuOpenConsole() {
        openManagedWindow(MizarWindowID.console)
    }

    @objc private func menuReloadConsole() {
        NotificationCenter.default.post(name: .mizarReloadConsole, object: nil)
    }

    // MARK: - Window Policy & Signals

    private func installWindowLifecycleObservers() {
        let center = NotificationCenter.default
        let showNames: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didDeminiaturizeNotification,
        ]
        for name in showNames {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let window = note.object as? NSWindow, Self.isManagedAppWindow(window) else {
                        return
                    }
                    self?.ensureRegularActivationPolicy()
                }
            }
            windowObservers.append(observer)
        }

        let closeObserver = center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow, Self.isManagedAppWindow(window) else {
                    return
                }
                self?.scheduleActivationPolicySync(excluding: window)
            }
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
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.runWillTerminateOnce()
                    NSApp.terminate(nil)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func runWillTerminateOnce() {
        guard !didRunTermination else { return }
        didRunTermination = true
        statusBarController?.invalidate()
        statusBarController = nil
        engine.stopSynchronouslyForAppExit()
    }

    @objc private func handleExternalReopen() {
        Task { @MainActor [weak self] in
            self?.openManagedWindow(MizarWindowID.console)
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
                openManagedWindow(MizarWindowID.console)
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
