import AppKit
import MizarCore
import SwiftUI

struct QRCodeView: View {
    @ObservedObject var engine: EngineController
    @State private var selectedEndpointID: String?
    @State private var targetMode: TargetMode = .play
    @State private var copied = false

    private enum TargetMode: String, CaseIterable, Identifiable {
        case play, admin
        var label: String { self == .play ? MizarStrings.text("Stream (/play)") : MizarStrings.text("Admin Console") }
        var id: String { rawValue }
    }

    private var activeEndpoint: NetworkEndpoint? {
        if let id = selectedEndpointID, let found = engine.endpoints.first(where: { $0.id == id }) {
            return found
        }
        return engine.endpoints.first
    }

    private var targetURL: String {
        if let ep = activeEndpoint {
            return targetMode == .play ? ep.playURL(port: engine.webPort) : ep.adminURL(port: engine.webPort)
        }
        return targetMode == .play ? engine.primaryPlayURL : "https://127.0.0.1:\(engine.webPort)"
    }

    var body: some View {
        VStack(spacing: 14) {
            if !engine.canShareRemoteLinks {
                Text(MizarStrings.text("No web address is available. Check your remote account, access settings, and network."))
                    .foregroundStyle(.secondary)
            } else {
                Text(targetMode == .play ? MizarStrings.text("Scan to open /play in your browser") : MizarStrings.text("Scan to open Mizar Console"))
                    .font(.headline)

                Picker(MizarStrings.text("Destination"), selection: $targetMode) {
                    ForEach(TargetMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if engine.endpoints.count > 1 {
                    Picker(MizarStrings.text("Network Address"), selection: Binding(
                        get: { activeEndpoint?.id ?? "" },
                        set: { selectedEndpointID = $0 }
                    )) {
                        ForEach(engine.endpoints) { ep in
                            Text("\(ep.kind.label) · \(ep.address)")
                                .tag(ep.id)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if let qr = NetworkDiscovery.makeQRCodeImage(from: targetURL, size: 210) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 210, height: 210)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                }

                Text(targetURL)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)

                if let ep = activeEndpoint {
                    Text(MizarStrings.text("Add %@ as the host in Moonlight or VoidLink.", "\(ep.address)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button(copied ? MizarStrings.text("Link copied") : MizarStrings.text("Copy Link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(targetURL, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copied = false
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 360)
        .onAppear {
            engine.refreshLocalEnvironment()
        }
    }
}
