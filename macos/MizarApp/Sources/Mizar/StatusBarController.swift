import AppKit
import Combine
import MizarCore
import SwiftUI

/// Native AppKit `NSStatusItem` + lazily created/destroyed `NSPopover`.
///
/// Replaces SwiftUI `MenuBarExtra(.window)` to eliminate hidden `NSWindow` retention,
/// ControlCenter `NSSceneFenceAction` churn, and WindowServer `Invalid window` logs.
/// Observes ONLY `engine.menuBarPresence` so telemetry/log updates never repaint the status icon.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let engine: EngineController
    private let notifications: HostNotifications
    private let openOnboarding: () -> Void
    private let openConsole: () -> Void
    private let openQRCode: () -> Void
    private let openPairing: () -> Void

    private let statusItem: NSStatusItem
    private var popover: NSPopover?
    private var presenceCancellable: AnyCancellable?

    init(
        engine: EngineController,
        notifications: HostNotifications,
        openOnboarding: @escaping () -> Void,
        openConsole: @escaping () -> Void,
        openQRCode: @escaping () -> Void,
        openPairing: @escaping () -> Void
    ) {
        self.engine = engine
        self.notifications = notifications
        self.openOnboarding = openOnboarding
        self.openConsole = openConsole
        self.openQRCode = openQRCode
        self.openPairing = openPairing

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        applyPresence(engine.menuBarPresence.state)
        presenceCancellable = engine.menuBarPresence.$state
            .removeDuplicates()
            .sink { [weak self] state in
                self?.applyPresence(state)
            }
    }

    func closePopover() {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            teardownPopover()
        }
    }

    func invalidate() {
        presenceCancellable?.cancel()
        presenceCancellable = nil
        closePopover()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        if let popover, popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let button = statusItem.button else { return }
        openPopover(relativeTo: button)
    }

    private func openPopover(relativeTo button: NSStatusBarButton) {
        teardownPopover()

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let rootView = MenuBarView(
            engine: engine,
            notifications: notifications,
            openOnboarding: { [weak self] in
                self?.closePopover()
                self?.openOnboarding()
            },
            openConsole: { [weak self] in
                self?.closePopover()
                self?.openConsole()
            },
            openQRCode: { [weak self] in
                self?.closePopover()
                self?.openQRCode()
            },
            openPairing: { [weak self] in
                self?.closePopover()
                self?.openPairing()
            }
        )

        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        self.popover = popover

        engine.setUIVisible(true, source: .popover)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        teardownPopover()
    }

    private func teardownPopover() {
        engine.setUIVisible(false, source: .popover)
        popover?.delegate = nil
        popover?.contentViewController = nil
        popover = nil
    }

    private func applyPresence(_ state: MenuBarPresenceState) {
        guard let button = statusItem.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let image = NSImage(
            systemSymbolName: state.symbolName,
            accessibilityDescription: state.accessibilityLabel
        )?.withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.toolTip = state.tooltip
        button.setAccessibilityLabel(state.accessibilityLabel)
        button.setAccessibilityTitle(state.accessibilityLabel)
    }
}
