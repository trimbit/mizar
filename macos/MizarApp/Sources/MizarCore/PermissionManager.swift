import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import ServiceManagement

public enum PermissionManager {
    public static func currentSnapshot() -> PermissionSnapshot {
        let screenRecording = CGPreflightScreenCaptureAccess()
        let accessibility = AXIsProcessTrusted()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        // On macOS 14+, ScreenCaptureKit system audio shares the "Screen & System Audio Recording" TCC grant.
        return PermissionSnapshot(
            screenRecording: screenRecording,
            accessibility: accessibility,
            systemAudio: screenRecording,
            microphoneGranted: mic
        )
    }

    public static func request(_ kind: MizarPermissionKind) {
        switch kind {
        case .screenRecording, .systemAudio:
            requestScreenRecording()
        case .accessibility:
            requestAccessibility()
        case .microphone:
            requestMicrophone()
        }
    }

    public static func openSettings(for kind: MizarPermissionKind) {
        switch kind {
        case .screenRecording, .systemAudio:
            openScreenRecordingSettings()
        case .accessibility:
            openAccessibilitySettings()
        case .microphone:
            openMicrophoneSettings()
        }
    }

    public static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        openPrivacyPane("Privacy_ScreenCapture")
    }

    public static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openPrivacyPane("Privacy_Accessibility")
    }

    public static func requestMicrophone() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        } else {
            openPrivacyPane("Privacy_Microphone")
        }
    }

    public static func openScreenRecordingSettings() {
        openPrivacyPane("Privacy_ScreenCapture")
    }

    public static func openAccessibilitySettings() {
        openPrivacyPane("Privacy_Accessibility")
    }

    public static func openMicrophoneSettings() {
        openPrivacyPane("Privacy_Microphone")
    }

    private static func openPrivacyPane(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}

public enum LoginItemManager {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public static var statusKey: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "enabled"
        case .requiresApproval: return "requiresApproval"
        case .notRegistered: return "notRegistered"
        case .notFound: return "notFound"
        @unknown default: return "unknown"
        }
    }

    public static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return MizarStrings.text("Enabled")
        case .requiresApproval: return MizarStrings.text("Allow in System Settings")
        case .notRegistered: return MizarStrings.text("Disabled")
        case .notFound: return MizarStrings.text("Requires the packaged app")
        @unknown default: return MizarStrings.text("Unknown")
        }
    }

    public static func bridgeDictionary() -> [String: Any] {
        [
            "enabled": isEnabled,
            "status": statusKey,
            "statusDescription": statusDescription
        ]
    }

    public static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
