import MizarCore
import SwiftUI

struct PinPairingView: View {
    @ObservedObject var engine: EngineController
    @Environment(\.dismiss) private var dismiss

    @State private var pin = ""
    @State private var deviceName = ""
    @State private var submitting = false
    @State private var errorMessage: String?
    @State private var pairedSuccess = false

    private var sanitizedPin: String {
        String(pin.filter(\.isNumber).prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("配对 Moonlight / VoidLink 设备")
                .font(.headline)

            Text("在客户端选择这台 Mac (\(engine.hostDisplayName)) 发起配对后，将屏幕上显示的 4 位 PIN 码输入下方：")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                TextField("4 位 PIN 码（例如 1234）", text: $pin)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3.monospacedDigit())
                    .onChange(of: pin) { _, newValue in
                        let filtered = String(newValue.filter(\.isNumber).prefix(4))
                        if filtered != newValue {
                            pin = filtered
                        }
                    }

                TextField("设备名称（例如 iPad Pro）", text: $deviceName)
                    .textFieldStyle(.roundedBorder)
            }

            if let err = errorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if pairedSuccess {
                Label("配对成功！客户端现在可以直接发起串流。", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                Button(submitting ? "配对中..." : "确认配对") {
                    submitPin()
                }
                .buttonStyle(.borderedProminent)
                .disabled(submitting || sanitizedPin.count != 4)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func submitPin() {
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
            }
        }
    }
}
