import AppKit
import Combine
import MizarCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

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

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

struct MizarWKWebView: NSViewRepresentable {
    let engine: EngineController
    let webPort: Int
    let tokenGeneration: Int
    let reloadTrigger: Int
    let openQRCode: () -> Void
    let onLoadStarted: () -> Void
    let onLoadFinished: () -> Void
    let onLoadFailed: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            engine: engine,
            openQRCode: openQRCode,
            onLoadStarted: onLoadStarted,
            onLoadFinished: onLoadFinished,
            onLoadFailed: onLoadFailed
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        let weakProxy = WeakScriptMessageHandler(target: context.coordinator)
        controller.add(weakProxy, name: LoopbackSecurity.bridgeMessageHandlerName)

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = NSColor.windowBackgroundColor

        context.coordinator.attach(webView: webView, userContentController: controller)
        context.coordinator.syncConfigurationAndLoad(
            webPort: webPort,
            tokenGeneration: tokenGeneration,
            reloadTrigger: reloadTrigger,
            token: engine.currentLocalAuthToken
        )
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.openQRCode = openQRCode
        context.coordinator.onLoadStarted = onLoadStarted
        context.coordinator.onLoadFinished = onLoadFinished
        context.coordinator.onLoadFailed = onLoadFailed
        context.coordinator.syncConfigurationAndLoad(
            webPort: webPort,
            tokenGeneration: tokenGeneration,
            reloadTrigger: reloadTrigger,
            token: engine.currentLocalAuthToken
        )
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let engine: EngineController
        var openQRCode: () -> Void
        var onLoadStarted: () -> Void
        var onLoadFinished: () -> Void
        var onLoadFailed: (String) -> Void

        private weak var webView: WKWebView?
        private weak var userContentController: WKUserContentController?
        private var eventCancellable: AnyCancellable?
        private var lastLoadedGeneration = -1
        private var lastLoadedPort = -1
        private var lastReloadTrigger = 0
        private var expectedPort = 47990

        init(
            engine: EngineController,
            openQRCode: @escaping () -> Void,
            onLoadStarted: @escaping () -> Void,
            onLoadFinished: @escaping () -> Void,
            onLoadFailed: @escaping (String) -> Void
        ) {
            self.engine = engine
            self.openQRCode = openQRCode
            self.onLoadStarted = onLoadStarted
            self.onLoadFinished = onLoadFinished
            self.onLoadFailed = onLoadFailed
        }

        func attach(webView: WKWebView, userContentController: WKUserContentController) {
            self.webView = webView
            self.userContentController = userContentController
            eventCancellable = engine.hostEvents
                .receive(on: DispatchQueue.main)
                .sink { [weak self] event in
                    self?.pushHostEvent(event)
                }
        }

        func detach() {
            eventCancellable?.cancel()
            eventCancellable = nil
            userContentController?.removeScriptMessageHandler(forName: LoopbackSecurity.bridgeMessageHandlerName)
            userContentController?.removeAllUserScripts()
            webView?.navigationDelegate = nil
            webView?.uiDelegate = nil
        }

        func syncConfigurationAndLoad(
            webPort: Int,
            tokenGeneration: Int,
            reloadTrigger: Int,
            token: String?
        ) {
            guard let webView, let controller = userContentController else { return }
            let needsReinject = (tokenGeneration != lastLoadedGeneration) || (webPort != lastLoadedPort)
            let needsReload = (reloadTrigger != lastReloadTrigger)
            guard needsReinject || needsReload else { return }

            expectedPort = webPort
            lastLoadedGeneration = tokenGeneration
            lastLoadedPort = webPort
            lastReloadTrigger = reloadTrigger

            if needsReinject {
                controller.removeAllUserScripts()
                let scriptSource = MizarBridgeScriptBuilder.buildBootstrapScript(
                    webPort: webPort,
                    shellVersion: EngineController.shellVersion,
                    localToken: token
                )
                let userScript = WKUserScript(
                    source: scriptSource,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: true
                )
                controller.addUserScript(userScript)
            }

            onLoadStarted()
            if let url = URL(string: "https://127.0.0.1:\(webPort)/") {
                if needsReload && !needsReinject, webView.url != nil {
                    webView.reload()
                } else {
                    webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
                }
            }
        }

        private func pushHostEvent(_ event: MizarHostEvent) {
            guard let webView else { return }
            // Never forward sensitive values; tokenRotated contains only generation + webPort.
            let js = MizarBridgeScriptBuilder.buildHostEventScript(type: event.type, data: event.data)
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        // MARK: - WKNavigationDelegate

        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let space = challenge.protectionSpace
            if LoopbackSecurity.shouldTrustServerChallenge(
                authMethod: space.authenticationMethod,
                host: space.host,
                port: space.port,
                expectedPort: expectedPort
            ), let trust = space.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if url.absoluteString == "about:blank" {
                decisionHandler(.allow)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "https" || scheme == "http" else {
                decisionHandler(.cancel)
                return
            }

            if LoopbackSecurity.isPlayRoute(url, expectedPort: expectedPort) {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }

            if LoopbackSecurity.isAllowedAdminNavigation(url, expectedPort: expectedPort) {
                if navigationAction.targetFrame == nil {
                    // target="_blank" to another admin page -> load in main view
                    webView.load(URLRequest(url: url))
                    decisionHandler(.cancel)
                } else {
                    decisionHandler(.allow)
                }
                return
            }

            // External link -> hand off to default browser
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoadFinished()
            pushHostEvent(MizarHostEvent(type: "hostStateChanged", data: engine.hostStateDictionary()))
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
            onLoadFailed(error.localizedDescription)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
            onLoadFailed(error.localizedDescription)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onLoadFailed("控制台渲染进程意外终止，请点击重试连接。")
        }

        // MARK: - WKUIDelegate

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url {
                if LoopbackSecurity.isAllowedAdminNavigation(url, expectedPort: expectedPort) {
                    webView.load(URLRequest(url: url))
                } else if let valid = LoopbackSecurity.validatedExternalURL(url.absoluteString) {
                    NSWorkspace.shared.open(valid)
                }
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let alert = NSAlert()
            alert.messageText = "Mizar"
            alert.informativeText = message
            alert.addButton(withTitle: "确定")
            if let window = webView.window {
                alert.beginSheetModal(for: window) { _ in completionHandler() }
            } else {
                alert.runModal()
                completionHandler()
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let alert = NSAlert()
            alert.messageText = "Mizar"
            alert.informativeText = message
            alert.addButton(withTitle: "确定")
            alert.addButton(withTitle: "取消")
            if let window = webView.window {
                alert.beginSheetModal(for: window) { resp in
                    completionHandler(resp == .alertFirstButtonReturn)
                }
            } else {
                completionHandler(alert.runModal() == .alertFirstButtonReturn)
            }
        }

        func webView(
            _ webView: WKWebView,
            runOpenPanelWith parameters: WKOpenPanelParameters,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping ([URL]?) -> Void
        ) {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            if let window = webView.window {
                panel.beginSheetModal(for: window) { response in
                    completionHandler(response == .OK ? panel.urls : nil)
                }
            } else {
                completionHandler(panel.runModal() == .OK ? panel.urls : nil)
            }
        }

        // MARK: - WKScriptMessageHandler

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == LoopbackSecurity.bridgeMessageHandlerName else { return }
            let origin = message.frameInfo.securityOrigin
            guard LoopbackSecurity.validateBridgeMessageOrigin(
                isMainFrame: message.frameInfo.isMainFrame,
                scheme: origin.protocol,
                host: origin.host,
                port: origin.port,
                expectedPort: expectedPort
            ) else {
                return
            }

            let request: BridgeRPCRequest
            do {
                request = try BridgeRPCValidator.parseRequest(message.body)
            } catch {
                if let dict = message.body as? [String: Any], let id = dict["id"] as? String, !id.isEmpty, id.count <= 64 {
                    sendRPCResponse(id: id, ok: false, result: nil, error: error.localizedDescription)
                }
                return
            }

            handleRPC(request)
        }

        private func handleRPC(_ req: BridgeRPCRequest) {
            switch req.method {
            case "getHostState":
                engine.refreshLocalEnvironment()
                sendRPCResponse(id: req.id, ok: true, result: engine.hostStateDictionary(), error: nil)

            case "getPermissions":
                engine.refreshLocalEnvironment()
                sendRPCResponse(id: req.id, ok: true, result: engine.permissionsDictionary(), error: nil)

            case "requestPermission":
                guard let rawKind = req.params["kind"] as? String,
                      let kind = MizarPermissionKind.parse(rawKind) else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: "Invalid permission kind")
                    return
                }
                PermissionManager.request(kind)
                engine.refreshLocalEnvironment()
                sendRPCResponse(id: req.id, ok: true, result: [
                    "requested": true,
                    "kind": kind.rawValue,
                    "permissions": engine.permissionsDictionary()
                ], error: nil)

            case "openPermissionSettings":
                guard let rawKind = req.params["kind"] as? String,
                      let kind = MizarPermissionKind.parse(rawKind) else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: "Invalid permission kind")
                    return
                }
                PermissionManager.openSettings(for: kind)
                sendRPCResponse(id: req.id, ok: true, result: [
                    "opened": true,
                    "kind": kind.rawValue
                ], error: nil)

            case "getLoginItem":
                engine.refreshLocalEnvironment()
                sendRPCResponse(id: req.id, ok: true, result: LoginItemManager.bridgeDictionary(), error: nil)

            case "setLoginItem":
                guard let enabled = req.params["enabled"] as? Bool else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: "Missing boolean 'enabled'")
                    return
                }
                do {
                    try LoginItemManager.setEnabled(enabled)
                    engine.refreshLocalEnvironment()
                    sendRPCResponse(id: req.id, ok: true, result: LoginItemManager.bridgeDictionary(), error: nil)
                } catch {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: error.localizedDescription)
                }

            case "pickFile":
                presentOpenPanel(req: req, directoriesOnly: false)

            case "pickDirectory":
                presentOpenPanel(req: req, directoriesOnly: true)

            case "exportDiagnostics":
                presentDiagnosticsSavePanel(req: req)

            case "getNetworkEndpoints":
                engine.refreshLocalEnvironment()
                sendRPCResponse(id: req.id, ok: true, result: engine.endpointsBridgeArray(), error: nil)

            case "copyText":
                let text = req.params["text"] as? String ?? ""
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                sendRPCResponse(id: req.id, ok: true, result: ["copied": true], error: nil)

            case "openExternal":
                guard let rawURL = req.params["url"] as? String,
                      let url = LoopbackSecurity.validatedExternalURL(rawURL) else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: "Invalid external URL")
                    return
                }
                NSWorkspace.shared.open(url)
                sendRPCResponse(id: req.id, ok: true, result: ["opened": true], error: nil)

            case "openPlay":
                let targetURL: URL
                if let rawURL = req.params["url"] as? String,
                   let validated = LoopbackSecurity.validatedExternalURL(rawURL) {
                    targetURL = validated
                } else {
                    targetURL = URL(string: "https://127.0.0.1:\(engine.webPort)/play")!
                }
                NSWorkspace.shared.open(targetURL)
                sendRPCResponse(id: req.id, ok: true, result: ["opened": true], error: nil)

            case "openQRCode":
                openQRCode()
                sendRPCResponse(id: req.id, ok: true, result: ["opened": true], error: nil)

            case "restartEngine":
                sendRPCResponse(id: req.id, ok: true, result: ["restarting": true], error: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.engine.restart()
                }

            case "quitApp":
                sendRPCResponse(id: req.id, ok: true, result: ["quitting": true], error: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    NSApp.terminate(nil)
                }

            default:
                sendRPCResponse(id: req.id, ok: false, result: nil, error: "Unsupported method")
            }
        }

        private func presentOpenPanel(req: BridgeRPCRequest, directoriesOnly: Bool) {
            let panel = NSOpenPanel()
            panel.canChooseFiles = !directoriesOnly
            panel.canChooseDirectories = directoriesOnly
            panel.allowsMultipleSelection = !directoriesOnly && ((req.params["multiple"] as? Bool) ?? false)
            if let title = req.params["title"] as? String, !title.isEmpty {
                panel.title = title
            }
            if let prompt = req.params["prompt"] as? String, !prompt.isEmpty {
                panel.prompt = prompt
            }
            if let defaultPath = req.params["defaultPath"] as? String, !defaultPath.isEmpty {
                panel.directoryURL = URL(fileURLWithPath: (defaultPath as NSString).expandingTildeInPath)
            }
            if !directoriesOnly, let exts = req.params["allowedExtensions"] as? [String], !exts.isEmpty {
                let types = exts.compactMap { UTType(filenameExtension: $0.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
                if !types.isEmpty {
                    panel.allowedContentTypes = types
                }
            }

            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self else { return }
                if response == .OK {
                    let paths = panel.urls.map(\.path)
                    self.sendRPCResponse(id: req.id, ok: true, result: [
                        "cancelled": false,
                        "path": paths.first as Any,
                        "paths": paths
                    ], error: nil)
                } else {
                    self.sendRPCResponse(id: req.id, ok: true, result: [
                        "cancelled": true,
                        "path": NSNull(),
                        "paths": []
                    ], error: nil)
                }
            }

            if let window = webView?.window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(panel.runModal())
            }
        }

        private func presentDiagnosticsSavePanel(req: BridgeRPCRequest) {
            let panel = NSSavePanel()
            panel.title = "导出 Mizar 诊断报告"
            panel.canCreateDirectories = true

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            let payload = req.params["payload"]
            let isTextReport = (payload is String)
            if isTextReport {
                panel.nameFieldStringValue = "mizar-diagnostics-\(stamp).txt"
            } else {
                panel.nameFieldStringValue = "mizar-diagnostics-\(stamp).json"
                panel.allowedContentTypes = [.json]
            }

            let outputData: Data
            if let str = payload as? String {
                outputData = Data(DiagnosticsExporter.sanitize(str).utf8)
            } else if let obj = payload, JSONSerialization.isValidJSONObject(obj),
                      let jsonData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
                outputData = jsonData
            } else {
                outputData = Data(engine.buildDiagnosticReport().utf8)
            }

            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self else { return }
                guard response == .OK, let dest = panel.url else {
                    self.sendRPCResponse(id: req.id, ok: true, result: [
                        "saved": false,
                        "cancelled": true,
                        "path": NSNull()
                    ], error: nil)
                    return
                }
                do {
                    try outputData.write(to: dest, options: .atomic)
                    self.sendRPCResponse(id: req.id, ok: true, result: [
                        "saved": true,
                        "cancelled": false,
                        "path": dest.path
                    ], error: nil)
                } catch {
                    self.sendRPCResponse(id: req.id, ok: false, result: nil, error: error.localizedDescription)
                }
            }

            if let window = webView?.window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(panel.runModal())
            }
        }

        private func sendRPCResponse(id: String, ok: Bool, result: Any?, error: String?) {
            guard let webView else { return }
            let js = MizarBridgeScriptBuilder.buildBridgeResponseScript(
                id: id,
                ok: ok,
                result: result,
                error: error
            )
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}
