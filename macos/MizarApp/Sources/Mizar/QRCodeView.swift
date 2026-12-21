import AppKit
import MizarCore
import SwiftUI

struct QRCodeView: View {
    @ObservedObject var engine: EngineController
    @State private var selectedEndpointID: String?
    @State private var targetMode: TargetMode = .play
    @State private var copied = false

    private enum TargetMode: String, CaseIterable, Identifiable {
        case play = "/play 串流"
        case admin = "管理控制台"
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
                Text("暂无可分享的网页地址，请检查远程账号、访问范围和网络。")
                    .foregroundStyle(.secondary)
            } else {
                Text(targetMode == .play ? "扫码在浏览器打开 /play" : "扫码打开 Mizar 控制台")
                    .font(.headline)

                Picker("目标页面", selection: $targetMode) {
                    ForEach(TargetMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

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
        }
        .padding(22)
        .frame(width: 360)
        .onAppear {
            engine.refreshLocalEnvironment()
        }
    }
}
