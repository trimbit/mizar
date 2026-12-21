import AppKit
import MizarCore
import SwiftUI

/// Compact native permission fallback shown only when core macOS TCC permissions are missing
/// or when opened explicitly before the WKWebView console is ready.
struct OnboardingView: View {
    @ObservedObject var engine: EngineController
    let onOpenConsole: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mizar.suppressAutoOnboarding") private var suppressAutoOnboarding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.08, green: 0.14, blue: 0.30), Color(red: 0.11, green: 0.38, blue: 0.58)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 44, height: 44)
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("授予 Mizar 必需权限")
                        .font(.title3.bold())
                    Text("本机控制台已自动保护，授权完成后可直接使用；远程浏览器访问可在控制台按需启用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(spacing: 10) {
                permissionCard(
                    title: "屏幕与系统音频录制",
                    subtitle: "用于画面采集、虚拟显示器与系统声音",
                    granted: engine.permissions.screenRecording,
                    onGrant: { PermissionManager.requestScreenRecording() }
                )
                permissionCard(
                    title: "辅助功能",
                    subtitle: "用于远程键盘、鼠标与快捷键控制",
                    granted: engine.permissions.accessibility,
                    onGrant: { PermissionManager.requestAccessibility() }
                )
            }

            if engine.permissions.screenRecording && engine.status?.screenCaptureAllowed == false {
                HStack {
                    Text("已检测到屏幕录制权限，请重启核心使其生效。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("重启核心") {
                        engine.restart()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            HStack {
                Toggle("下次启动不再自动提示", isOn: $suppressAutoOnboarding)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button("稍后") {
                    dismiss()
                }
                Button("打开控制台") {
                    onOpenConsole()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            engine.pollNow()
        }
    }

    private func permissionCard(
        title: String,
        subtitle: String,
        granted: Bool,
        onGrant: @escaping () -> Void
    ) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Text("已授权")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                Button("去授权", action: onGrant)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}
