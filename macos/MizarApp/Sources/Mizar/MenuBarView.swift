import AppKit
import MizarCore
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var engine: EngineController
    @ObservedObject var notifications: HostNotifications
    let openOnboarding: () -> Void
    let openConsole: () -> Void
    let openQRCode: () -> Void
    let openPairing: () -> Void

    @State private var copiedEndpointID: String?
    @State private var isDisconnecting = false
    @State private var actionFeedback: String?
    @State private var confirmDisconnect = false

    private var pairingPending: Bool {
        engine.lifecycle.isActive && engine.status?.pairingPending == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection

            if !engine.permissions.coreReady {
                menuRow(title: MizarStrings.text("Permission Setup"), icon: "exclamationmark.triangle", action: openOnboarding)
            }
            if let err = engine.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .help(err)
            }
            if let sessions = engine.status?.sessions, !sessions.isEmpty {
                activeSessionsCard(sessions)
            }

            if let endpoint = engine.primaryEndpoint {
                copyAddressRow(
                    id: endpoint.id,
                    label: MizarStrings.text("Moonlight · %@ (%@)", endpoint.address, endpoint.kind.label),
                    url: endpoint.address
                )
            } else {
                Label(MizarStrings.text("No network address available"), systemImage: "network.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button(action: openPairing) {
                    Label(MizarStrings.text(pairingPending ? "Pairing requested" : "Pair with PIN"),
                          systemImage: pairingPending ? "person.badge.plus" : "number")
                        .frame(maxWidth: .infinity)
                }
                .foregroundStyle(pairingPending ? Color.accentColor : Color.primary)
                .disabled(!engine.lifecycle.isActive)
                Button(action: openQRCode) {
                    Label(MizarStrings.text("QR Code"), systemImage: "qrcode")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!engine.canShareRemoteLinks)
                .help(engine.canShareRemoteLinks ? MizarStrings.text("Show QR Code for /play") :
                      MizarStrings.text("No web address is available. Check your remote account, access settings, and network."))
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            if let feedback = notifications.problem ?? actionFeedback {
                Text(feedback).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Divider()
            HStack(spacing: 8) {
                Button(action: openConsole) {
                    Label(MizarStrings.text("Open Mizar Console"), systemImage: "macwindow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(",", modifiers: .command)
                moreMenu
            }
            .controlSize(.large)
        }
        .padding(14)
        .frame(width: 344)
        .onAppear {
            engine.refreshLocalEnvironment()
            engine.pollNow()
        }
        .onChange(of: engine.status?.sessions.map(\.id)) { _, _ in confirmDisconnect = false }
        .onDisappear { confirmDisconnect = false }
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.08, green: 0.14, blue: 0.30), Color(red: 0.11, green: 0.38, blue: 0.58)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 38, height: 38)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Mizar")
                        .font(.headline)
                    if let ver = engine.status?.version, !ver.isEmpty {
                        Text("v\(ver)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    statusPill
                }

                Text(engine.hostDisplayName)
                    .font(.subheadline)
                    .foregroundStyle(.primary)

            }
        }
    }

    private var statusPill: some View {
        let color: Color = {
            if !engine.permissions.coreReady { return .orange }
            switch engine.lifecycle {
            case .running: return .green
            case .streaming: return .cyan
            case .starting: return .blue
            case .degraded: return .orange
            case .unresponsive: return .orange
            case .stopped: return .secondary
            case .error: return .red
            }
        }()

        let text = !engine.permissions.coreReady && engine.lifecycle.isActive ? MizarStrings.text("Permissions required") : engine.lifecycle.label

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
    }

    private func activeSessionsCard(_ sessions: [ActiveSessionInfo]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(MizarStrings.text("Active Sessions (%@)", "\(sessions.count)"), systemImage: "display")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    confirmDisconnect = true
                } label: {
                    Text(isDisconnecting ? MizarStrings.text("Disconnecting…") : MizarStrings.text("Disconnect"))
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isDisconnecting)
            }

            if confirmDisconnect {
                HStack {
                    Button(MizarStrings.text("Cancel")) { confirmDisconnect = false }
                    Spacer()
                    Button(MizarStrings.text("Disconnect all streams"), role: .destructive) {
                        confirmDisconnect = false
                        disconnectAll()
                    }
                }
                .controlSize(.small)
            }
            ForEach(sessions.prefix(3)) { session in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(session.displayName)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Text(session.transportLabel)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.cyan.opacity(0.16), in: Capsule())
                        }
                        if !session.metadataLine.isEmpty {
                            Text(session.metadataLine)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if sessions.count > 3 {
                Button(MizarStrings.text("Show all devices"), action: openConsole)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var moreMenu: some View {
        Menu {
            if engine.canShareRemoteLinks {
                Button(MizarStrings.text("Open /play in Browser")) {
                    if let url = URL(string: engine.primaryPlayURL) { NSWorkspace.shared.open(url) }
                }
                Menu(MizarStrings.text("Copy web address")) {
                    ForEach(engine.endpoints) { endpoint in
                        Button("\(endpoint.kind.label) · \(endpoint.address)") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(endpoint.playURL(port: engine.webPort), forType: .string)
                        }
                    }
                }
                Divider()
            }
            Menu(MizarStrings.text("Notifications")) {
                ForEach(HostNoticeCategory.allCases, id: \.self) { category in
                    Toggle(notificationTitle(category), isOn: Binding(
                        get: { notifications.enabled.contains(category) },
                        set: { notifications.set(category, enabled: $0) }
                    ))
                    .disabled(notifications.requesting)
                }
            }
            Menu(MizarStrings.text("System Permissions")) {
                Button(MizarStrings.text("Permission Setup"), action: openOnboarding)
                Button(MizarStrings.text("Screen & System Audio Recording")) {
                    PermissionManager.requestScreenRecording()
                }
                Button(MizarStrings.text("Accessibility (Remote Input)")) {
                    PermissionManager.requestAccessibility()
                }
            }
            Toggle(MizarStrings.text("Open at Login"), isOn: Binding(
                get: { engine.loginItemEnabled },
                set: { engine.toggleLoginItem($0) }
            ))
            if LoginItemManager.statusKey == "requiresApproval" {
                Text(MizarStrings.text("Approval required"))
            }
            Divider()
            if engine.lifecycle.isActive {
                Button(MizarStrings.text("Restart Core")) { engine.restart() }
            } else {
                Button(MizarStrings.text("Start Streaming Core")) { engine.start() }
            }
            Button(MizarStrings.text("Quit Mizar")) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle").accessibilityLabel(MizarStrings.text("More"))
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(MizarStrings.text("More"))
    }

    private func notificationTitle(_ category: HostNoticeCategory) -> String {
        switch category {
        case .pairing: return MizarStrings.text("Pairing requests and new devices")
        case .streaming: return MizarStrings.text("Stream start and end")
        case .interruption: return MizarStrings.text("Unexpected disconnections")
        case .recovery: return MizarStrings.text("Core recovery")
        }
    }

    private func copyAddressRow(id: String, label: String, url: String) -> some View {
        let isCopied = copiedEndpointID == id
        return menuRow(
            title: isCopied ? MizarStrings.text("Copied %@", "\(url)") : label,
            icon: isCopied ? "checkmark.circle.fill" : "doc.on.doc"
        ) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url, forType: .string)
            copiedEndpointID = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                if copiedEndpointID == id {
                    copiedEndpointID = nil
                }
            }
        }
    }

    private func menuRow(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
    }

    private func disconnectAll() {
        isDisconnecting = true
        Task {
            defer { isDisconnecting = false }
            do {
                let count = try await engine.disconnectAllSessions()
                actionFeedback = MizarStrings.text("Disconnected remote sessions (%@)", "\(count)")
            } catch {
                actionFeedback = error.localizedDescription
            }
        }
    }
}
