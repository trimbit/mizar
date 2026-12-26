import MizarCore
import SwiftUI

struct PinPairingView: View {
    @ObservedObject var engine: EngineController
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private func closeView() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    @FocusState private var pinFocused: Bool
    @State private var pin = ""
    @State private var deviceName = ""
    @State private var submitting = false
    @State private var errorMessage: String?
    @State private var pairedSuccess = false

    private func digits(_ value: String) -> String {
        String(value.filter { $0.isASCII && $0.isNumber }.prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(MizarStrings.text("Pair a Moonlight / VoidLink Device"))
                .font(.headline)

            Text(MizarStrings.text("Select this Mac (%@) on your client, then enter the four-digit PIN it displays.", "\(engine.hostDisplayName)"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                TextField(MizarStrings.text("Four-digit PIN"), text: $pin)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3.monospacedDigit())
                    .focused($pinFocused)
                    .disabled(submitting)
                    .onSubmit { submitPin() }
                    .onChange(of: pin) { _, newValue in
                        let filtered = digits(newValue)
                        if filtered != newValue {
                            pin = filtered
                        }
                    }

                TextField(MizarStrings.text("Device name (e.g. iPad Pro)"), text: $deviceName)
                    .textFieldStyle(.roundedBorder)
            }

            if let err = errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if pairedSuccess {
                Label(MizarStrings.text("Paired successfully. You can now stream from your client."), systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            HStack {
                Spacer()
                Button(MizarStrings.text("Close")) { closeView() }
                Button(submitting ? MizarStrings.text("Pairing…") : MizarStrings.text("Pair")) {
                    submitPin()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(submitting || digits(pin).count != 4)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { pinFocused = true }
    }

    private func submitPin() {
        let sanitizedPin = digits(pin)
        guard !submitting, sanitizedPin.count == 4 else { return }
        submitting = true
        errorMessage = nil
        pairedSuccess = false
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { submitting = false }
            do {
                try await engine.pairClient(pin: sanitizedPin, name: name.isEmpty ? "Mizar Client" : name)
                pairedSuccess = true
                pin = ""
            } catch {
                errorMessage = error.localizedDescription
                pinFocused = true
            }
        }
    }
}
