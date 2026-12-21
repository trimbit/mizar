import AppKit
import MizarCore
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var engine: EngineController
    let openOnboarding: () -> Void
    let openConsole: () -> Void
    let openQRCode: () -> Void
    let openPairing: () -> Void

    @State private var copiedEndpointID: String?
    @State private var isDisconnecting = false
    @State private var actionFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if let err = engine.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            Button {
                openConsole()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "macwindow")
                    Text(MizarStrings.text("Open Mizar Console"))
                        .fontWeight(.semibold)
                    Spacer()
                    Text("⌘,")
                        .font(.caption.monospaced())
                        .opacity(0.8)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if let sessions = engine.status?.sessions, !sessions.isEmpty {
                activeSessionsCard(sessions)
            }

            quickActionsSection

            Divider()

            permissionsSection

            Divider()

            footerSection
        }
        .padding(14)
        .frame(width: 344)
        .onAppear {
            engine.pollNow()
        }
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

                if let ep = engine.primaryEndpoint {
                    Text(verbatim: "\(ep.kind.label) · \(ep.address):\(engine.webPort)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "127.0.0.1:\(engine.webPort)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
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
                Button(role: .destructive) {
                    disconnectAll()
                } label: {
                    Text(isDisconnecting ? MizarStrings.text("Disconnecting…") : MizarStrings.text("Disconnect"))
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isDisconnecting)
            }

            ForEach(sessions) { session in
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
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var quickActionsSection: some View {
        VStack(spacing: 4) {
            if engine.canShareRemoteLinks {
                ForEach(engine.endpoints.prefix(2)) { ep in
                    copyAddressRow(
                        id: ep.id,
                        label: MizarStrings.text("Copy %@ (%@)", "\(ep.kind.label)", "\(ep.address)"),
                        url: ep.playURL(port: engine.webPort)
                    )
                }
                menuRow(title: MizarStrings.text("Show QR Code for /play"), icon: "qrcode") {
                    openQRCode()
                }
                menuRow(title: MizarStrings.text("Open /play in Browser"), icon: "play.rectangle") {
                    if let url = URL(string: engine.primaryPlayURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                Text(MizarStrings.text("No web address is available. Check your remote account, access settings, and network."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            menuRow(title: MizarStrings.text("Pair New Device (Moonlight PIN)"), icon: "plus.circle") {
                openPairing()
            }
            if let feedback = actionFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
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

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(MizarStrings.text("System Permissions"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !engine.permissions.coreReady {
                    Button(MizarStrings.text("Permission Setup")) {
                        openOnboarding()
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
            }

            permissionRow(
                title: MizarStrings.text("Screen & System Audio Recording"),
                granted: engine.permissions.screenRecording,
                action: { PermissionManager.requestScreenRecording() }
            )
            permissionRow(
                title: MizarStrings.text("Accessibility (Remote Input)"),
                granted: engine.permissions.accessibility,
                action: { PermissionManager.requestAccessibility() }
            )
        }
    }

    private func permissionRow(title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.system(size: 13))
            Text(title)
                .font(.subheadline)
            Spacer()
            if !granted {
                Button(MizarStrings.text("Grant Access"), action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
    }

    private var footerSection: some View {
        VStack(spacing: 6) {
            HStack {
                Toggle(isOn: Binding(
                    get: { engine.loginItemEnabled },
                    set: { engine.toggleLoginItem($0) }
                )) {
                    Label(MizarStrings.text("Open at Login"), systemImage: "power")
                        .font(.subheadline)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                if LoginItemManager.statusKey == "requiresApproval" {
                    Text(MizarStrings.text("Approval required"))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            Divider()

            HStack(spacing: 8) {
                Spacer()

                if engine.lifecycle.isActive {
                    Button(MizarStrings.text("Restart Core")) {
                        engine.restart()
                    }
                } else {
                    Button(MizarStrings.text("Start Streaming Core")) {
                        engine.start()
                    }
                }

                Button(MizarStrings.text("Quit Mizar")) {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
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
