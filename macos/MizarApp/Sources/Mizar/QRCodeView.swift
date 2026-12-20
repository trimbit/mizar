import AppKit
import MizarCore
import SwiftUI

struct QRCodeView: View {
    @ObservedObject var engine: EngineController
    @State private var selectedEndpointID: String?
    @State private var copied = false

    private var activeEndpoint: NetworkEndpoint? {
        if let id = selectedEndpointID, let found = engine.endpoints.first(where: { $0.id == id }) {
            return found
        }
        return engine.endpoints.first
    }

    private var targetURL: String {
        if let ep = activeEndpoint {
            return ep.playURL(port: engine.webPort)
        }
        return engine.primaryPlayURL
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("扫码在浏览器打开 Mizar /play")
                .font(.headline)

            if engine.endpoints.count > 1 {
                Picker("网络地址", selection: Binding(
                    get: { activeEndpoint?.id ?? "" },
                    set: { selectedEndpointID = $0 }
                )) {
                    ForEach(engine.endpoints) { ep in
                        Text("\(ep.kind.rawValue) · \(ep.address)")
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
                Text("Moonlight / VoidLink 客户端添加主机地址：\(ep.address)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button(copied ? "已复制链接" : "复制链接") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(targetURL, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    copied = false
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(22)
        .frame(width: 340)
        .onAppear {
            engine.refreshLocalEnvironment()
        }
    }
}
