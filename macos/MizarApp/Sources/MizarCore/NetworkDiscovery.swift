import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Darwin
import Foundation

public enum NetworkDiscovery {
    /// Classifies an IPv4 address + BSD interface name into LAN, Tailscale/VPN, or ignored (nil).
    public static func classify(interfaceName: String, ipv4Address: String) -> NetworkEndpointKind? {
        let parts = ipv4Address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 >= 0 && $0 <= 255 }) else {
            return nil
        }

        // Ignore loopback (127.0.0.0/8) and link-local (169.254.0.0/16)
        if parts[0] == 127 || (parts[0] == 169 && parts[1] == 254) {
            return nil
        }

        // Tailscale / CGNAT range: 100.64.0.0/10 (100.64.0.0 - 100.127.255.255)
        if parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127 {
            return .tailscale
        }

        // Other tunnel interfaces (WireGuard / ZeroTier / OpenVPN / EasyTier)
        if interfaceName.hasPrefix("utun") || interfaceName.hasPrefix("zt") || interfaceName.hasPrefix("wg") {
            return .tailscale
        }

        // Standard RFC1918 LAN addresses on physical/bridge interfaces
        let isRFC1918 = (parts[0] == 10)
            || (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31)
            || (parts[0] == 192 && parts[1] == 168)
        if isRFC1918 && (interfaceName.hasPrefix("en") || interfaceName.hasPrefix("bridge")) {
            return .lan
        }

        return nil
    }

    public static func discoverEndpoints() -> [NetworkEndpoint] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return []
        }
        defer { freeifaddrs(firstAddr) }

        var results: [NetworkEndpoint] = []
        var seen = Set<String>()

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0, (flags & IFF_LOOPBACK) == 0 else {
                continue
            }
            guard let addrPtr = current.pointee.ifa_addr, addrPtr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let iface = String(cString: current.pointee.ifa_name)
            var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let rc = getnameinfo(
                addrPtr,
                socklen_t(addrPtr.pointee.sa_len),
                &hostBuf,
                socklen_t(hostBuf.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard rc == 0 else { continue }
            let ip = String(cString: hostBuf)
            guard !seen.contains(ip) else { continue }
            guard let kind = classify(interfaceName: iface, ipv4Address: ip) else { continue }

            seen.insert(ip)
            results.append(NetworkEndpoint(interfaceName: iface, address: ip, kind: kind))
        }

        return results.sorted { lhs, rhs in
            if lhs.kind.priority != rhs.kind.priority {
                return lhs.kind.priority < rhs.kind.priority
            }
            if lhs.interfaceName != rhs.interfaceName {
                return lhs.interfaceName < rhs.interfaceName
            }
            return lhs.address < rhs.address
        }
    }

    public static func makeQRCodeImage(from text: String, size: CGFloat = 220) -> NSImage? {
        guard let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }

        let scaleX = size / outputImage.extent.width
        let scaleY = size / outputImage.extent.height
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let context = CIContext()
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }
}
