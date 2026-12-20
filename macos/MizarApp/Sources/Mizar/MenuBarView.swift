import AppKit
import MizarCore
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var engine: EngineController
    let openOnboarding: () -> Void
    let openSettings: () -> Void
    let openQRCode: () -> Void
    let openPairing: () -> Void

    @State private var copiedAddress = false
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
        .frame(width: 332)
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
                            colors: [Color(red: 0.11, green: 0.17, blue: 0.36), Color(red: 0.14, green: 0.45, blue: 0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 36, height: 36)
                Image(systemName: "sparkles")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Mizar")
                        .font(.headline)
                    Spacer()
                    statusPill
                }

                Text(engine.hostDisplayName)
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                if let ep = engine.primaryEndpoint {
                    Text("\(ep.kind.rawValue) · \(ep.address):\(engine.webPort)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("localhost:\(engine.webPort)")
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
            case .stopped: return .secondary
            case .error: return .red
            }
        }()

        let text = !engine.permissions.coreReady && engine.lifecycle.isActive ? "需授权限" : engine.lifecycle.label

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
                Label("当前连接", systemImage: "display")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive) {
                    disconnectAll()
                } label: {
                    Text(isDisconnecting ? "断开中..." : "断开全部")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isDisconnecting)
            }

            ForEach(sessions) { session in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(session.displayName)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(session.transportLabel)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.cyan.opacity(0.16), in: Capsule())
                    }
                    Text("\(session.width)×\(session.height) · \(session.fps) FPS · \(session.bitrateText)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var quickActionsSection: some View {
        VStack(spacing: 4) {
            menuRow(title: "配对新设备 (Moonlight PIN)", icon: "plus.circle") {
                openPairing()
            }
            menuRow(title: "显示连接二维码 (/play)", icon: "qrcode") {
                openQRCode()
            }
            menuRow(
                title: copiedAddress ? "已复制 \(engine.primaryPlayURL)" : "复制浏览器直连地址",
                icon: copiedAddress ? "checkmark.circle.fill" : "doc.on.doc"
            ) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(engine.primaryPlayURL, forType: .string)
                copiedAddress = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    copiedAddress = false
                }
            }
            menuRow(title: "打开 Web 高级管理台", icon: "safari") {
                NSWorkspace.shared.open(engine.localhostAdminURL)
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

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("系统权限")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !engine.permissions.coreReady {
                    Button("打开引导") {
                        openOnboarding()
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
            }

            permissionRow(
                title: "屏幕与系统音频录制",
                granted: engine.permissions.screenRecording,
                action: { PermissionManager.requestScreenRecording() }
            )
            permissionRow(
                title: "辅助功能（远程键鼠）",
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
                Button("去授权", action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
    }

    private var footerSection: some View {
        VStack(spacing: 6) {
            Toggle(isOn: Binding(
                get: { engine.loginItemEnabled },
                set: { engine.toggleLoginItem($0) }
            )) {
                Label("登录 Mac 时自动启动", systemImage: "power")
                    .font(.subheadline)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider()

            HStack(spacing: 8) {
                Button("控制台与设备…") {
                    openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)

                Spacer()

                if engine.lifecycle.isActive {
                    Button("重启") {
                        engine.restart()
                    }
                } else {
                    Button("启动") {
                        engine.start()
                    }
                }

                Button("退出") {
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
                actionFeedback = "已断开 \(count) 个连接"
            } catch {
                actionFeedback = error.localizedDescription
            }
        }
    }
}
