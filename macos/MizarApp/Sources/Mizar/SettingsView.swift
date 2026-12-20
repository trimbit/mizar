import AppKit
import MizarCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var engine: EngineController
    let openPairing: () -> Void
    let openQRCode: () -> Void

    @State private var selectedTab = 0
    @State private var feedbackMessage: String?
    @State private var copiedDiagnostics = false

    var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tabItem { Label("概览", systemImage: "gauge.with.dots.needle.33percent") }
                .tag(0)

            devicesTab
                .tabItem { Label("设备", systemImage: "ipad.and.iphone") }
                .tag(1)

            permissionsAndNetworkTab
                .tabItem { Label("权限与网络", systemImage: "network") }
                .tag(2)

            diagnosticsTab
                .tabItem { Label("诊断与日志", systemImage: "doc.text.magnifyingglass") }
                .tag(3)
        }
        .padding(16)
        .onAppear {
            engine.pollNow()
        }
    }

    private var generalTab: some View {
        Form {
            Section("服务状态") {
                LabeledContent("运行状态") {
                    Text(engine.lifecycle.label)
                        .fontWeight(.semibold)
                }
                LabeledContent("主机名称") {
                    Text(engine.hostDisplayName)
                }
                LabeledContent("核心版本") {
                    Text(engine.status?.version.isEmpty == false ? (engine.status?.version ?? "-") : "连接中...")
                        .monospaced()
                }
                LabeledContent("Web 管理端口") {
                    Text("https://localhost:\(engine.webPort)")
                        .monospaced()
                }
                HStack {
                    if engine.lifecycle.isActive {
                        Button("重启核心") { engine.restart() }
                        Button("停止服务") { engine.stop() }
                    } else {
                        Button("启动服务") { engine.start() }
                            .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                    Button("打开 Web 高级设置") {
                        NSWorkspace.shared.open(engine.localhostAdminURL)
                    }
                }
            }

            Section("系统集成") {
                Toggle("登录 Mac 时自动启动 Mizar", isOn: Binding(
                    get: { engine.loginItemEnabled },
                    set: { engine.toggleLoginItem($0) }
                ))
                LabeledContent("登录项状态") {
                    Text(LoginItemManager.statusDescription)
                        .foregroundStyle(.secondary)
                }
            }

            if let sessions = engine.status?.sessions, !sessions.isEmpty {
                Section("活跃会话 (\(sessions.count))") {
                    ForEach(sessions) { s in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.displayName).font(.subheadline.weight(.medium))
                                Text("\(s.transportLabel) · \(s.width)×\(s.height) @ \(s.fps) FPS · \(s.bitrateText)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                    Button("断开全部远程连接", role: .destructive) {
                        Task {
                            _ = try? await engine.disconnectAllSessions()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var devicesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已配对的 Moonlight / VoidLink 设备")
                        .font(.headline)
                    Text("配对状态安全保留在既有 ~/.config/sunshine/sunshine_state.json 中。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    openPairing()
                } label: {
                    Label("PIN 配对新设备", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }

            if let msg = feedbackMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            let clients = engine.status?.pairedClients ?? []
            if clients.isEmpty {
                ContentUnavailableView(
                    "暂无已配对设备",
                    systemImage: "ipad.and.iphone",
                    description: Text("在 Moonlight / VoidLink 中添加本机 IP 并发起配对，然后点击右上角输入 4 位 PIN。")
                )
                .frame(maxHeight: .infinity)
            } else {
                List(clients) { client in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.displayName)
                                .font(.subheadline.weight(.medium))
                            Text(client.uuid)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("取消配对", role: .destructive) {
                            unpair(client)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var permissionsAndNetworkTab: some View {
        Form {
            Section("macOS 隐私权限") {
                permissionItem(
                    name: "屏幕与系统音频录制",
                    granted: engine.permissions.screenRecording,
                    action: { PermissionManager.openScreenRecordingSettings() }
                )
                permissionItem(
                    name: "辅助功能（远程键鼠控制）",
                    granted: engine.permissions.accessibility,
                    action: { PermissionManager.openAccessibilitySettings() }
                )
                permissionItem(
                    name: "麦克风（可选，仅透传麦克风时需要）",
                    granted: engine.permissions.microphoneGranted,
                    action: { PermissionManager.openMicrophoneSettings() }
                )
            }

            Section("可用网络地址") {
                if engine.endpoints.isEmpty {
                    Text("未检测到可用的局域网或 VPN IPv4 地址。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(engine.endpoints) { ep in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(ep.kind.rawValue) (\(ep.interfaceName))")
                                    .font(.subheadline.weight(.medium))
                                Text(ep.playURL(port: engine.webPort))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Button("复制 /play") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(ep.playURL(port: engine.webPort), forType: .string)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Button {
                    openQRCode()
                } label: {
                    Label("显示连接二维码", systemImage: "qrcode")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var diagnosticsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时引擎日志")
                        .font(.headline)
                    Text("导出诊断报告会自动脱敏家目录路径及敏感字段。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(copiedDiagnostics ? "已复制脱敏报告" : "复制脱敏诊断报告") {
                    let report = engine.buildDiagnosticReport()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                    copiedDiagnostics = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        copiedDiagnostics = false
                    }
                }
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
                .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
        }
    }

    private func permissionItem(name: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
            Text(name)
            Spacer()
            Button(granted ? "查看设置" : "去授权", action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private func unpair(_ client: PairedClientInfo) {
        Task {
            do {
                try await engine.unpairClient(uuid: client.uuid)
                feedbackMessage = "已取消配对 \(client.displayName)"
            } catch {
                feedbackMessage = error.localizedDescription
            }
        }
    }
}
