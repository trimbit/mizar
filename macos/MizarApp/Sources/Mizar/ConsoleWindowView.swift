import AppKit
import MizarCore
import SwiftUI

extension Notification.Name {
    static let mizarReloadConsole = Notification.Name("io.github.trimbit.mizar.reloadConsole")
}

struct ConsoleWindowView: View {
    @ObservedObject var engine: EngineController
    let openQRCode: () -> Void
    let openPairing: () -> Void

    @State private var webLoadError: String?
    @State private var webLoaded = false
    @State private var showLogsSheet = false
    @State private var reloadTrigger = 0

    private var showWebView: Bool {
        engine.lifecycle.isReady && engine.tokenReady && engine.currentLocalAuthToken != nil && webLoadError == nil
    }

    private var canShowFallback: Bool {
        !showWebView || !webLoaded
    }

    var body: some View {
        ZStack {
            if engine.lifecycle.isReady && engine.tokenReady, engine.currentLocalAuthToken != nil {
                MizarWKWebView(
                    engine: engine,
                    webPort: engine.webPort,
                    tokenGeneration: engine.tokenGeneration,
                    reloadTrigger: reloadTrigger,
                    openQRCode: openQRCode,
                    onLoadStarted: {
                        webLoadError = nil
                    },
                    onLoadFinished: {
                        webLoaded = true
                        webLoadError = nil
                    },
                    onLoadFailed: { message in
                        webLoaded = false
                        webLoadError = message
                    }
                )
                .opacity(webLoaded && webLoadError == nil ? 1 : 0)
            }

            if canShowFallback {
                fallbackOverlay
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 600, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: .mizarReloadConsole)) { _ in
            triggerRetry()
        }
        .onChange(of: engine.tokenGeneration) { _, _ in
            webLoaded = false
            webLoadError = nil
        }
        .onChange(of: engine.currentGeneration) { _, _ in
            webLoaded = false
            webLoadError = nil
        }
        .onChange(of: engine.lifecycle) { _, next in
            if !next.isReady {
                webLoaded = false
            }
        }
        .sheet(isPresented: $showLogsSheet) {
            ConsoleLogsSheet(engine: engine)
        }
        .onAppear {
            engine.pollNow()
        }
    }

    @ViewBuilder
    private var fallbackOverlay: some View {
        let isError = {
            if webLoadError != nil { return true }
            switch engine.lifecycle {
            case .error, .degraded, .unresponsive:
                return true
            default:
                break
            }
            if engine.lifecycle.isActive && engine.tokenLoadError != nil && !engine.tokenReady { return true }
            return false
        }()

        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.08, green: 0.14, blue: 0.30),
                                Color(red: 0.11, green: 0.36, blue: 0.56)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 64, height: 64)
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "sparkles")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(isError ? Color.orange : Color.white)
            }

            VStack(spacing: 6) {
                Text(fallbackTitle)
                    .font(.title2.weight(.semibold))
                Text(fallbackSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            if !isError && engine.lifecycle.isActive {
                ProgressView()
                    .controlSize(.regular)
                    .padding(.top, 2)
            }

            if !engine.permissions.coreReady {
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.orange)
                    Text("尚未授予屏幕录制或辅助功能权限，部分串流能力需授权后生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 10) {
                if case .stopped = engine.lifecycle {
                    Button("启动核心服务") {
                        engine.start()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("重试连接") {
                        triggerRetry()
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button("重启核心") {
                    webLoadError = nil
                    webLoaded = false
                    engine.restart()
                }
                .buttonStyle(.bordered)

                Button("系统权限") {
                    if !engine.permissions.screenRecording {
                        PermissionManager.openScreenRecordingSettings()
                    } else if !engine.permissions.accessibility {
                        PermissionManager.openAccessibilitySettings()
                    } else {
                        PermissionManager.openScreenRecordingSettings()
                    }
                }
                .buttonStyle(.bordered)

                Button("查看日志") {
                    showLogsSheet = true
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)

            if engine.lifecycle.isActive {
                HStack(spacing: 14) {
                    Button("PIN 配对") {
                        openPairing()
                    }
                    .buttonStyle(.link)
                    Button("连接二维码") {
                        openQRCode()
                    }
                    .buttonStyle(.link)
                }
                .font(.caption)
                .padding(.top, 4)
            }
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var fallbackTitle: String {
        if let _ = webLoadError {
            return "控制台页面加载失败"
        }
        switch engine.lifecycle {
        case .stopped:
            return "Mizar 核心服务已停止"
        case .error:
            return "Mizar 核心服务异常"
        case .degraded:
            return "Mizar 核心部分不可用"
        case .unresponsive:
            return "Mizar 核心服务无响应"
        case .starting:
            return "正在启动 Mizar 控制台…"
        case .running, .streaming:
            if engine.tokenLoadError != nil && !engine.tokenReady {
                return "无法读取本机安全令牌"
            }
            return "正在建立安全控制台连接…"
        }
    }

    private var fallbackSubtitle: String {
        if let err = webLoadError {
            return err
        }
        if let detail = engine.lifecycle.detailMessage {
            return detail
        }
        if let tokenErr = engine.tokenLoadError, !engine.tokenReady {
            return tokenErr
        }
        if let lastErr = engine.lastError {
            return lastErr
        }
        switch engine.lifecycle {
        case .stopped:
            return "点击下方“启动核心服务”重新拉起 Mizar 串流引擎。"
        case .starting:
            return "正在初始化视频采集、网络监听和本机安全令牌，请稍候。"
        case .running, .streaming:
            return "正在加载 https://127.0.0.1:\(engine.webPort)/"
        case .degraded:
            return "控制通道已连接，但部分能力尚未就绪，可尝试重试或查看日志。"
        case .unresponsive:
            return "核心进程未响应健康检查，可尝试重试连接或重启核心服务。"
        case .error:
            return "请查看日志或尝试重启核心服务。"
        }
    }

    private func triggerRetry() {
        webLoadError = nil
        webLoaded = false
        if !engine.lifecycle.isActive {
            engine.start()
            return
        }
        if !engine.tokenReady {
            engine.retryTokenLoad()
            return
        }
        reloadTrigger += 1
    }
}

private struct ConsoleLogsSheet: View {
    @ObservedObject var engine: EngineController
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mizar 引擎实时日志")
                        .font(.headline)
                    Text("导出诊断报告会自动脱敏家目录和敏感字段。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(copied ? "已复制诊断报告" : "复制诊断报告") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(engine.buildDiagnosticReport(), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copied = false
                    }
                }
                .buttonStyle(.bordered)
                Button("关闭") { dismiss() }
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
                .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
        }
        .padding(18)
        .frame(width: 700, height: 420)
    }
}
