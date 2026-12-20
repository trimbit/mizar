import AppKit
import MizarCore
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var engine: EngineController
    let onOpenSettings: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mizar.suppressAutoOnboarding") private var suppressAutoOnboarding = false

    @State private var username = "mizar"
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var savingCreds = false
    @State private var credsError: String?
    @State private var credsSuccess = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.11, green: 0.17, blue: 0.36), Color(red: 0.14, green: 0.45, blue: 0.68)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)
                    Image(systemName: "sparkles")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("欢迎使用 Mizar")
                        .font(.title2.bold())
                    Text("完成下面两步准备，即可从 iPad、手机或电脑高速直连这台 Mac。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            // Step 1: Initial admin credentials
            stepCard(
                step: 1,
                title: "设置访问密码",
                done: engine.status?.credentialsConfigured == true || credsSuccess
            ) {
                if engine.status?.credentialsConfigured == true || credsSuccess {
                    Text("已配置管理与 /play 登录凭据。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("凭据仅保存在本机，用于保护 Web 控制台和浏览器 /play 串流。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            TextField("用户名", text: $username)
                                .textFieldStyle(.roundedBorder)
                            SecureField("设置密码", text: $password)
                                .textFieldStyle(.roundedBorder)
                            SecureField("确认密码", text: $confirmPassword)
                                .textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            if let err = credsError {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                            Spacer()
                            Button(savingCreds ? "保存中..." : "保存密码") {
                                saveInitialCredentials()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(savingCreds || password.isEmpty || password != confirmPassword)
                        }
                    }
                }
            }

            // Step 2: macOS TCC permissions
            stepCard(
                step: 2,
                title: "授予 macOS 系统权限",
                done: engine.permissions.coreReady
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    permissionActionRow(
                        title: "屏幕与系统音频录制",
                        subtitle: "用于零拷贝画面采集、虚拟显示器与原生系统音频",
                        granted: engine.permissions.screenRecording,
                        onGrant: { PermissionManager.requestScreenRecording() }
                    )
                    permissionActionRow(
                        title: "辅助功能",
                        subtitle: "用于接收远程键盘、鼠标与快捷键输入",
                        granted: engine.permissions.accessibility,
                        onGrant: { PermissionManager.requestAccessibility() }
                    )
                    if engine.permissions.screenRecording && engine.status?.screenCaptureAllowed == false {
                        HStack {
                            Text("已检测到屏幕录制权限，请重启 Mizar 核心使其生效。")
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
                }
            }

            // Step 3: Ready to connect
            stepCard(
                step: 3,
                title: "准备就绪，开始连接",
                done: engine.permissions.coreReady && engine.status?.credentialsConfigured == true
            ) {
                HStack(spacing: 14) {
                    if let qr = NetworkDiscovery.makeQRCodeImage(from: engine.primaryPlayURL, size: 96) {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 96, height: 96)
                            .padding(6)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("浏览器免安装直连 (/play)")
                            .font(.subheadline.weight(.semibold))
                        Text(engine.primaryPlayURL)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                        Text("Moonlight / VoidLink 客户端直接添加主机 IP：\(engine.primaryEndpoint?.address ?? "localhost")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Toggle("下次启动不再自动弹出此向导", isOn: $suppressAutoOnboarding)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button("打开控制台") {
                    onOpenSettings()
                    dismiss()
                }
                Button("完成") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear {
            engine.pollNow()
        }
    }

    private func stepCard<Content: View>(
        step: Int,
        title: String,
        done: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : "\(step).circle.fill")
                    .foregroundStyle(done ? .green : .accentColor)
                    .font(.system(size: 16))
                Text(title)
                    .font(.headline)
                Spacer()
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func permissionActionRow(
        title: String,
        subtitle: String,
        granted: Bool,
        onGrant: @escaping () -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("已授权", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                Button("打开系统设置", action: onGrant)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private func saveInitialCredentials() {
        guard password == confirmPassword else {
            credsError = "两次输入的密码不一致"
            return
        }
        savingCreds = true
        credsError = nil
        Task {
            defer { savingCreds = false }
            do {
                try await engine.setupInitialCredentials(
                    username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password
                )
                credsSuccess = true
                password = ""
                confirmPassword = ""
            } catch {
                credsError = error.localizedDescription
            }
        }
    }
}
