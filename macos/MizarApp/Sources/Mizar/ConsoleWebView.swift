import AppKit
import Combine
import MizarCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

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
    let isCovered: Bool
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
        // A covered page must not keep receiving key presses.
        if isCovered, let window = webView.window,
           let responder = window.firstResponder as? NSView, responder.isDescendant(of: webView) {
            window.makeFirstResponder(nil)
        }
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
        private var expectedPort = MizarDefaults.defaultWebPort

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
            // The token can be cleared between two view updates. Wait for the next one instead of loading without it.
            guard !needsReinject || token != nil else { return }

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
            onLoadFailed(MizarStrings.text("The console renderer stopped unexpectedly. Try reconnecting."))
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
            alert.addButton(withTitle: MizarStrings.text("OK"))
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
            alert.addButton(withTitle: MizarStrings.text("OK"))
            alert.addButton(withTitle: MizarStrings.text("Cancel"))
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
                sendRPCResponse(id: req.id, ok: true, result: engine.hostStateDictionary(), error: nil)

            case "getPermissions":
                engine.refreshPermissionsNow()
                sendRPCResponse(id: req.id, ok: true, result: engine.permissionsDictionary(), error: nil)

            case "requestPermission":
                guard let rawKind = req.params["kind"] as? String,
                      let kind = MizarPermissionKind.parse(rawKind) else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: MizarStrings.text("Invalid permission kind"))
                    return
                }
                PermissionManager.request(kind)
                engine.refreshPermissionsNow()
                sendRPCResponse(id: req.id, ok: true, result: [
                    "requested": true,
                    "kind": kind.rawValue,
                    "permissions": engine.permissionsDictionary()
                ], error: nil)

            case "openPermissionSettings":
                guard let rawKind = req.params["kind"] as? String,
                      let kind = MizarPermissionKind.parse(rawKind) else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: MizarStrings.text("Invalid permission kind"))
                    return
                }
                PermissionManager.openSettings(for: kind)
                sendRPCResponse(id: req.id, ok: true, result: [
                    "opened": true,
                    "kind": kind.rawValue
                ], error: nil)

            case "getLoginItem":
                engine.refreshLoginItemNow()
                sendRPCResponse(id: req.id, ok: true, result: LoginItemManager.bridgeDictionary(), error: nil)

            case "setLoginItem":
                guard let enabled = req.params["enabled"] as? Bool else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: MizarStrings.text("Missing boolean 'enabled'"))
                    return
                }
                do {
                    try LoginItemManager.setEnabled(enabled)
                    engine.refreshLoginItemNow()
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
                engine.refreshEndpointsNow()
                sendRPCResponse(id: req.id, ok: true, result: engine.endpointsBridgeArray(), error: nil)

            case "copyText":
                let text = req.params["text"] as? String ?? ""
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                sendRPCResponse(id: req.id, ok: true, result: ["copied": true], error: nil)

            case "openExternal":
                guard let rawURL = req.params["url"] as? String,
                      let url = LoopbackSecurity.validatedExternalURL(rawURL) else {
                    sendRPCResponse(id: req.id, ok: false, result: nil, error: MizarStrings.text("Invalid external URL"))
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
                sendRPCResponse(id: req.id, ok: false, result: nil, error: MizarStrings.text("Unsupported method"))
            }
        }

        private func selectedApplication(at url: URL) -> [String: Any]? {
            guard url.pathExtension.lowercased() == "app",
                  let bundle = Bundle(url: url),
                  let executable = bundle.executableURL,
                  FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
            var result: [String: Any] = [
                "name": (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent,
                "executablePath": executable.path
            ]
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            if let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 192, pixelsHigh: 192, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: bitmap) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                icon.draw(in: NSRect(x: 0, y: 0, width: 192, height: 192))
                NSGraphicsContext.restoreGraphicsState()
                result["iconPNG"] = bitmap.representation(using: .png, properties: [:])?.base64EncodedString()
            }
            return result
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
            if !directoriesOnly {
                var types: [UTType] = []
                if let typeIDs = req.params["allowedTypes"] as? [String], !typeIDs.isEmpty {
                    types.append(contentsOf: typeIDs.compactMap { UTType($0) })
                }
                if let exts = req.params["allowedExtensions"] as? [String], !exts.isEmpty {
                    for rawExt in exts {
                        let ext = rawExt.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                        if ext == "app" {
                            types.append(.applicationBundle)
                        } else if let ut = UTType(filenameExtension: ext) {
                            types.append(ut)
                        }
                    }
                }
                if !types.isEmpty {
                    panel.allowedContentTypes = types
                }
                if types.contains(.applicationBundle) || types.contains(.application) {
                    panel.treatsFilePackagesAsDirectories = false
                }
            }

            let isAppPicker: Bool = {
                if directoriesOnly { return false }
                if let typeIDs = req.params["allowedTypes"] as? [String],
                   typeIDs.contains(UTType.applicationBundle.identifier) || typeIDs.contains(UTType.application.identifier) {
                    return true
                }
                if let exts = req.params["allowedExtensions"] as? [String],
                   exts.map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() }) == ["app"] {
                    return true
                }
                return false
            }()

            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self else { return }
                if response == .OK {
                    let paths = panel.urls.map(\.path)
                    var result: [String: Any] = [
                        "cancelled": false,
                        "path": paths.first as Any,
                        "paths": paths
                    ]
                    if isAppPicker, let url = panel.urls.first {
                        result["application"] = self.selectedApplication(at: url)
                    }
                    self.sendRPCResponse(id: req.id, ok: true, result: result, error: nil)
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
            let isSettings = (req.params["payload"] as? [String: Any])?["format"] as? String == "mizar-settings-v1"
            panel.title = isSettings ? MizarStrings.text("Export Mizar Settings") : MizarStrings.text("Export Mizar Diagnostics")
            panel.canCreateDirectories = true

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            let payload = req.params["payload"]
            let isTextReport = (payload is String)
            if isTextReport {
                panel.nameFieldStringValue = "mizar-diagnostics-\(stamp).txt"
            } else {
                panel.nameFieldStringValue = isSettings ? "mizar-settings-\(stamp).json" : "mizar-diagnostics-\(stamp).json"
                panel.allowedContentTypes = [.json]
            }

            let outputData: Data
            if let str = payload as? String {
                outputData = Data(DiagnosticsExporter.sanitize(str, localToken: engine.currentLocalAuthToken).utf8)
            } else if let obj = payload, JSONSerialization.isValidJSONObject(obj),
                      let jsonData = try? JSONSerialization.data(
                        withJSONObject: DiagnosticsExporter.sanitizedJSON(obj, localToken: engine.currentLocalAuthToken),
                        options: [.prettyPrinted, .sortedKeys]
                      ) {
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
