import Foundation

public enum DiagnosticsExporter {
    /// Masks usernames, home paths, and potential bearer/secret strings before sharing diagnostics.
    public static func sanitize(_ text: String, homeDirectory: String = NSHomeDirectory()) -> String {
        var result = text
        if !homeDirectory.isEmpty {
            result = result.replacingOccurrences(of: homeDirectory, with: "~")
        }
        let patterns = [
            #"(?i)(password|passwd|secret|token|authorization|cookie)\s*[:=]\s*[^\s,;\"']+"#,
            #"(?i)\"password\"\s*:\s*\"[^\"]*\""#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1=<REDACTED>")
            }
        }
        return result
    }

    public static func buildReport(
        appVersion: String,
        bundleID: String,
        lifecycle: EngineLifecycleState,
        status: EngineStatusPayload?,
        permissions: PermissionSnapshot,
        endpoints: [NetworkEndpoint],
        recentLogs: [String]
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
                lines.append("  - [\(ep.kind.rawValue)] \(ep.interfaceName): \(ep.address)")
            }
        }

        lines.append("")
        lines.append("=== Recent Engine Logs (last \(recentLogs.count) lines) ===")
        for line in recentLogs {
            lines.append(sanitize(line))
        }
        return lines.joined(separator: "\n")
    }
}
