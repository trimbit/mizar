import AppKit
import MizarCore
import SwiftUI

/// Compact native permission fallback shown only when core macOS TCC permissions are missing
/// or when opened explicitly before the WKWebView console is ready.
struct OnboardingView: View {
    @ObservedObject var engine: EngineController
    let onOpenConsole: () -> Void
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mizar.suppressAutoOnboarding") private var suppressAutoOnboarding = false

    private func closeView() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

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
                    Text(MizarStrings.text("Grant Mizar access"))
                        .font(.title3.bold())
                    Text(MizarStrings.text("Your local console is already protected. After granting access, you can enable remote browsers in the console."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(spacing: 10) {
                permissionCard(
                    title: MizarStrings.text("Screen & System Audio Recording"),
                    subtitle: MizarStrings.text("For screen capture, virtual displays, and system audio"),
                    granted: engine.permissions.screenRecording,
                    onGrant: { PermissionManager.requestScreenRecording() }
                )
                permissionCard(
                    title: MizarStrings.text("Accessibility"),
                    subtitle: MizarStrings.text("For remote keyboard, mouse, and shortcut control"),
                    granted: engine.permissions.accessibility,
                    onGrant: { PermissionManager.requestAccessibility() }
                )
            }

            if engine.permissions.screenRecording && engine.status?.screenCaptureAllowed == false {
                HStack {
                    Text(MizarStrings.text("Screen recording access granted. Restart the core to apply it."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(MizarStrings.text("Restart Core")) {
                        engine.restart()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            HStack {
                Toggle(MizarStrings.text("Don’t show this on startup"), isOn: $suppressAutoOnboarding)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button(MizarStrings.text("Later")) {
                    closeView()
                }
                Button(MizarStrings.text("Open Console")) {
                    onOpenConsole()
                    closeView()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            engine.setPermissionUIVisible(true)
        }
        .onDisappear {
            engine.setPermissionUIVisible(false)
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
                Text(MizarStrings.text("Granted"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                Button(MizarStrings.text("Grant Access"), action: onGrant)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}
