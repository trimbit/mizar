import Foundation

public enum DiagnosticsExporter {
    private static let sensitiveKey = #"password|passwd|secret|token|authorization|cookie|credential|api[_-]?key|pkey|private[_-]?key|salt|mizar_session|webrtc_ice_servers"#
    // Drop the entire value, even for quoted JSON, spaces, or multiple cookies.
    private static let secret = try! NSRegularExpression(
        pattern: "(?i)(?:" + sensitiveKey
            + #")["']?\s*[:=]|\bbearer\s+|\b(?:https?|turns?|stun)://?[^\s/]+@|\bturns?:[^\s/]+@"#
    )

    public static func sanitize(_ text: String, homeDirectory: String = NSHomeDirectory(), localToken: String? = nil) -> String {
        var result = text
        if let localToken, !localToken.isEmpty {
            result = result.replacingOccurrences(of: localToken, with: "<REDACTED>")
        }
        if !homeDirectory.isEmpty {
            result = result.replacingOccurrences(of: homeDirectory, with: "~")
        }
        return result.components(separatedBy: "\n").map { line in
            let range = NSRange(line.startIndex..., in: line)
            guard let match = secret.firstMatch(in: line, range: range),
                  let start = Range(match.range, in: line)?.lowerBound else { return line }
            return String(line[..<start]) + "<REDACTED>"
        }.joined(separator: "\n")
    }

    public static func sanitizedJSON(_ value: Any, localToken: String?) -> Any {
        if let object = value as? [String: Any] {
            var clean: [String: Any] = [:]
            for (key, item) in object {
                let name = sanitize(key, localToken: localToken)
                if key.range(of: sensitiveKey, options: [.regularExpression, .caseInsensitive]) != nil {
                    clean[name] = "<REDACTED>"
                } else {
                    clean[name] = sanitizedJSON(item, localToken: localToken)
                }
            }
            return clean
        }
        if let array = value as? [Any] {
            return array.map { sanitizedJSON($0, localToken: localToken) }
        }
        if let string = value as? String {
            return sanitize(string, localToken: localToken)
        }
        return value
    }

    public static func buildReport(
        appVersion: String,
        bundleID: String,
        lifecycle: EngineLifecycleState,
        status: EngineStatusPayload?,
        permissions: PermissionSnapshot,
        endpoints: [NetworkEndpoint],
        recentLogs: [String],
        localToken: String? = nil
    ) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var lines: [String] = [
            "=== Mizar Diagnostic Report ===",
            "Generated: \(ISO8601DateFormatter().string(from: Date()))",
            "App Version: \(appVersion)",
            "Bundle ID: \(bundleID)",
            "macOS: \(os)",
            "Engine Lifecycle: \(lifecycle.label)",
            "Permissions: screenRecording=\(permissions.screenRecording), accessibility=\(permissions.accessibility), microphone=\(permissions.microphoneGranted)"
        ]

        if let s = status {
            lines.append("Core Instance: \(s.instanceId) (PID \(s.pid), gen \(s.generation))")
            lines.append("Core Readiness: \(s.readiness.rawValue) (httpReady=\(s.httpReady), tokenReady=\(s.localAuthTokenReady))")
            lines.append("Core Version: \(s.version)")
            lines.append("Host Name: \(s.hostName)")
            lines.append("Web Port: \(s.webPort)")
            lines.append("Credentials Configured: \(s.credentialsConfigured)")
            lines.append("Core Screen Capture Allowed: \(s.screenCaptureAllowed)")
            lines.append("Active Sessions: \(s.activeSessions)")
            lines.append("Paired Clients: \(s.pairedClients.count)")
        } else {
            lines.append("Core Status: unavailable")
        }

        if endpoints.isEmpty {
            lines.append("Network Endpoints: none detected")
        } else {
            lines.append("Network Endpoints:")
            for ep in endpoints {
                lines.append("  - [\(ep.kind.label)] \(ep.interfaceName): \(ep.address)")
            }
        }

        lines.append("")
        lines.append("=== Recent Engine Logs (last \(recentLogs.count) lines) ===")
        lines.append(contentsOf: recentLogs)
        return sanitize(lines.joined(separator: "\n"), localToken: localToken)
    }
}
