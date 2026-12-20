import Foundation

public enum LoopbackSecurity {
    public static let localTokenHeaderName = "X-Mizar-Local-Token"
    public static let bridgeMessageHandlerName = "mizarBridge"

    /// Strictly checks whether a host string represents a loopback interface.
    /// Rejects non-loopback IPs, subdomains like `127.0.0.1.evil.com`, and `localhost.localdomain`.
    public static func isLoopbackHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") && host.count >= 2 {
            host = String(host.dropFirst().dropLast())
        }
        switch host {
        case "127.0.0.1", "localhost", "::1":
            return true
        default:
            return false
        }
    }

    /// Determines whether an NSURLAuthenticationChallenge should trust a self-signed certificate.
    /// Strictly limited to `NSURLAuthenticationMethodServerTrust` on loopback hosts and (optionally) the expected port.
    public static func shouldTrustServerChallenge(
        authMethod: String,
        host: String,
        port: Int,
        expectedPort: Int? = nil
    ) -> Bool {
        guard authMethod == NSURLAuthenticationMethodServerTrust else {
            return false
        }
        guard isLoopbackHost(host) else {
            return false
        }
        if let expectedPort, expectedPort > 0, port > 0 && port != expectedPort {
            return false
        }
        return true
    }

    /// Validates that a WKScriptMessage came from the main frame of our exact loopback HTTPS origin.
    public static func validateBridgeMessageOrigin(
        isMainFrame: Bool,
        scheme: String,
        host: String,
        port: Int,
        expectedPort: Int
    ) -> Bool {
        guard isMainFrame else { return false }
        guard scheme.lowercased() == "https" else { return false }
        guard isLoopbackHost(host) else { return false }
        let effectivePort = port > 0 ? port : 443
        return effectivePort == expectedPort
    }

    /// Validates that an `openExternal` target uses http or https scheme with a non-empty host.
    public static func validatedExternalURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    /// Checks whether a URL navigates to the `/play` web streaming client on loopback.
    public static func isPlayRoute(_ url: URL, expectedPort: Int) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, isLoopbackHost(host) else {
            return false
        }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        guard port == expectedPort else { return false }
        let path = url.path
        return path == "/play" || path == "/play/" || path.hasPrefix("/play/")
    }

    public static func isAllowedAdminNavigation(_ url: URL, expectedPort: Int) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host, isLoopbackHost(host) else {
            return false
        }
        let port = url.port ?? 443
        guard port == expectedPort else { return false }
        let path = url.path
        return !(path == "/play" || path == "/play/" || path.hasPrefix("/play/"))
    }
}

public enum MizarPermissionKind: String, CaseIterable, Codable {
    case screenRecording
    case accessibility
    case systemAudio
    case microphone

    public static func parse(_ raw: String) -> MizarPermissionKind? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "screenRecording", "screen_recording", "screen":
            return .screenRecording
        case "accessibility":
            return .accessibility
        case "systemAudio", "system_audio", "audio":
            return .systemAudio
        case "microphone", "mic":
            return .microphone
        default:
            return nil
        }
    }
}

public struct BridgeRPCRequest: Equatable {
    public let id: String
    public let method: String
    public let params: [String: Any]

    public static func == (lhs: BridgeRPCRequest, rhs: BridgeRPCRequest) -> Bool {
        lhs.id == rhs.id && lhs.method == rhs.method
    }
}

public enum BridgeRPCError: LocalizedError, Equatable {
    case invalidPayload
    case invalidRequestID
    case unknownMethod(String)
    case invalidParameters(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload:
            return "Invalid bridge RPC payload"
        case .invalidRequestID:
            return "Invalid bridge RPC request id"
        case .unknownMethod(let name):
            return "Unsupported bridge method: \(name)"
        case .invalidParameters(let reason):
            return "Invalid parameters: \(reason)"
        }
    }
}

public enum BridgeRPCValidator {
    public static let allowedMethods: Set<String> = [
        "getHostState",
        "getPermissions",
        "requestPermission",
        "openPermissionSettings",
        "getLoginItem",
        "setLoginItem",
        "pickFile",
        "pickDirectory",
        "exportDiagnostics",
        "getNetworkEndpoints",
        "copyText",
        "openExternal",
        "openPlay",
        "openQRCode",
        "restartEngine",
        "quitApp"
    ]

    public static func parseRequest(_ body: Any) throws -> BridgeRPCRequest {
        guard let dict = body as? [String: Any] else {
            throw BridgeRPCError.invalidPayload
        }

        let idString: String
        if let s = dict["id"] as? String {
            idString = s
        } else if let n = dict["id"] as? NSNumber {
            idString = n.stringValue
        } else {
            throw BridgeRPCError.invalidRequestID
        }

        guard !idString.isEmpty, idString.count <= 64 else {
            throw BridgeRPCError.invalidRequestID
        }

        guard let method = dict["method"] as? String, !method.isEmpty else {
            throw BridgeRPCError.invalidPayload
        }
        guard allowedMethods.contains(method) else {
            throw BridgeRPCError.unknownMethod(method)
        }

        let params: [String: Any]
        if let rawParams = dict["params"] {
            if rawParams is NSNull {
                params = [:]
            } else if let pDict = rawParams as? [String: Any] {
                params = pDict
            } else {
                throw BridgeRPCError.invalidParameters("params must be an object")
            }
        } else {
            params = [:]
        }

        return BridgeRPCRequest(id: idString, method: method, params: params)
    }
}

public enum MizarBridgeScriptBuilder {
    public static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let jsonArray = String(data: data, encoding: .utf8),
              jsonArray.count >= 2 else {
            return "\"\""
        }
        return String(jsonArray.dropFirst().dropLast())
    }

    public static func jsJSONLiteral(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    /// Generates the `.atDocumentStart` main-frame-only script that:
    /// 1. Guards strictly on our loopback HTTPS origins.
    /// 2. Captures the local auth token in a private closure (never exposed on `window`, cookies, or storage).
    /// 3. Wraps `window.fetch` so ONLY same-origin `/api` and `/api/*` requests attach `X-Mizar-Local-Token`.
    /// 4. Exposes a frozen `window.__MIZAR__` RPC bridge backed by `WKScriptMessageHandler`.
    public static func buildBootstrapScript(
        webPort: Int,
        shellVersion: String,
        localToken: String?
    ) -> String {
        let tokenExpr = localToken.map(jsStringLiteral) ?? "null"
        let versionExpr = jsStringLiteral(shellVersion)
        let headerExpr = jsStringLiteral(LoopbackSecurity.localTokenHeaderName)
        let handlerExpr = jsStringLiteral(LoopbackSecurity.bridgeMessageHandlerName)

        return """
        (() => {
          "use strict";
          const expectedPort = \(webPort);
          const allowedOrigins = new Set([
            "https://127.0.0.1:" + expectedPort,
            "https://localhost:" + expectedPort,
            "https://[::1]:" + expectedPort
          ]);
          if (!allowedOrigins.has(window.location.origin)) {
            return;
          }
          if (window.__MIZAR__ && window.__MIZAR__.isNative) {
            return;
          }

          const localToken = \(tokenExpr);
          const tokenHeaderName = \(headerExpr);
          const handlerName = \(handlerExpr);

          const originalFetch = window.fetch.bind(window);
          const shouldAttachToken = (input) => {
            if (!localToken) return false;
            try {
              const rawUrl = typeof input === "string"
                ? input
                : (input instanceof URL ? input.href : (input && typeof input.url === "string" ? input.url : ""));
              if (!rawUrl) return false;
              const resolved = new URL(rawUrl, window.location.href);
              if (resolved.origin !== window.location.origin) return false;
              return resolved.pathname === "/api" || resolved.pathname.startsWith("/api/");
            } catch (_err) {
              return false;
            }
          };

          window.fetch = function mizarFetch(input, init) {
            if (!shouldAttachToken(input)) {
              return originalFetch(input, init);
            }
            const baseHeaders = new Headers(
              (init && init.headers)
                ? init.headers
                : (input instanceof Request ? input.headers : undefined)
            );
            baseHeaders.set(tokenHeaderName, localToken);
            if (input instanceof Request) {
              const mergedInit = Object.assign({}, init || {}, { headers: baseHeaders });
              return originalFetch(new Request(input, mergedInit));
            }
            const nextInit = Object.assign({}, init || {}, { headers: baseHeaders });
            return originalFetch(input, nextInit);
          };

          const pending = new Map();
          const listeners = new Set();
          let nextSeq = 1;

          const noTimeoutMethods = new Set(["pickFile", "pickDirectory", "exportDiagnostics"]);

          const settle = (id, ok, result, errorMessage) => {
            const entry = pending.get(id);
            if (!entry) return;
            pending.delete(id);
            if (entry.timer) clearTimeout(entry.timer);
            if (ok) {
              entry.resolve(result);
            } else {
              entry.reject(new Error(errorMessage || "Native bridge error"));
            }
          };

          const call = (method, params) => {
            const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[handlerName];
            if (!handler) {
              return Promise.reject(new Error("Mizar native bridge handler is unavailable"));
            }
            const id = "mizar-" + (nextSeq++);
            return new Promise((resolve, reject) => {
              let timer = null;
              if (!noTimeoutMethods.has(method)) {
                timer = setTimeout(() => settle(id, false, null, "Bridge call timed out: " + method), 30000);
              }
              pending.set(id, { resolve, reject, timer });
              try {
                handler.postMessage({ id, method, params: params || {} });
              } catch (err) {
                settle(id, false, null, err && err.message ? err.message : String(err));
              }
            });
          };

          window.addEventListener("mizar:bridge-response", (event) => {
            const detail = event && event.detail;
            if (!detail || typeof detail.id !== "string") return;
            settle(detail.id, Boolean(detail.ok), detail.result, detail.error);
          });

          window.addEventListener("mizar:host-event", (event) => {
            const detail = event && event.detail;
            if (!detail) return;
            for (const cb of Array.from(listeners)) {
              try { cb(detail); } catch (_err) {}
            }
          });

          const bridge = Object.freeze({
            isNative: true,
            platform: "macos",
            shellVersion: \(versionExpr),
            webPort: expectedPort,
            getHostState: () => call("getHostState"),
            getPermissions: () => call("getPermissions"),
            requestPermission: (kind) => call("requestPermission", { kind }),
            openPermissionSettings: (kind) => call("openPermissionSettings", { kind }),
            getLoginItem: () => call("getLoginItem"),
            setLoginItem: (enabled) => call("setLoginItem", { enabled: Boolean(enabled) }),
            pickFile: (options) => call("pickFile", options || {}),
            pickDirectory: (options) => call("pickDirectory", options || {}),
            exportDiagnostics: (payload) => call("exportDiagnostics", { payload }),
            getNetworkEndpoints: () => call("getNetworkEndpoints"),
            copyText: (text) => call("copyText", { text: String(text ?? "") }),
            openExternal: (url) => call("openExternal", { url: String(url ?? "") }),
            openPlay: (url) => call("openPlay", url ? { url: String(url) } : {}),
            openQRCode: () => call("openQRCode"),
            restartEngine: () => call("restartEngine"),
            quitApp: () => call("quitApp"),
            onHostEvent: (cb) => {
              if (typeof cb !== "function") return () => {};
              listeners.add(cb);
              return () => { listeners.delete(cb); };
            }
          });

          Object.defineProperty(window, "__MIZAR__", {
            value: bridge,
            writable: false,
            enumerable: true,
            configurable: false
          });
        })();
        """
    }

    public static func buildBridgeResponseScript(
        id: String,
        ok: Bool,
        result: Any?,
        error: String?
    ) -> String {
        var detail: [String: Any] = ["id": id, "ok": ok]
        if ok {
            detail["result"] = result ?? NSNull()
        } else {
            detail["error"] = error ?? "Unknown error"
        }
        let detailJSON = jsJSONLiteral(detail)
        return "window.dispatchEvent(new CustomEvent('mizar:bridge-response', { detail: \(detailJSON) }));"
    }

    public static func buildHostEventScript(type: String, data: [String: Any]) -> String {
        let payload: [String: Any] = [
            "type": type,
            "data": data,
            "timestamp": ISO8601DateFormatter().string(from: Date())
        ]
        let payloadJSON = jsJSONLiteral(payload)
        return "window.dispatchEvent(new CustomEvent('mizar:host-event', { detail: \(payloadJSON) }));"
    }
}
