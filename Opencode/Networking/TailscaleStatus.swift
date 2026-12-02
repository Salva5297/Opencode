import Darwin
import Foundation

/// Checks whether this iPhone is inside a Tailscale network. The Tailscale
/// VPN creates a `utun` interface with an address from the CGNAT range
/// 100.64.0.0/10 or the IPv6 prefix fd7a:115c:a1e0::/48. Other VPNs and the
/// carrier's addresses (`pdp_ip`) do not count.
enum TailscaleStatus {
    struct Report: Equatable {
        var connected: Bool
        var address: String?
    }

    static func current() -> Report {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else {
            return Report(connected: false, address: nil)
        }
        defer { freeifaddrs(head) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor?.pointee {
            cursor = entry.ifa_next

            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("utun"), let address = entry.ifa_addr else { continue }
            guard let text = numericAddress(address), isTailscaleAddress(text) else { continue }

            return Report(connected: true, address: text)
        }

        return Report(connected: false, address: nil)
    }

    /// IPv4 address in the 100.64.0.0/10 range or a Tailscale IPv6 one.
    static func isTailscaleAddress(_ address: String) -> Bool {
        let value = address.lowercased()
        if value.hasPrefix("fd7a:115c:a1e0:") {
            return true
        }

        let octets = value.split(separator: ".")
        guard octets.count == 4,
              octets[0] == "100",
              let second = Int(octets[1])
        else {
            return false
        }

        return (64...127).contains(second)
    }

    /// Server reachable over Tailscale: a Tailscale address or a MagicDNS name
    /// (`machine.tailnet.ts.net`).
    static func isTailscaleHost(_ host: String) -> Bool {
        let value = host.lowercased()
        return value.hasSuffix(".ts.net") || isTailscaleAddress(value)
    }

    private static func numericAddress(_ address: UnsafeMutablePointer<sockaddr>) -> String? {
        let length: socklen_t
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            length = socklen_t(MemoryLayout<sockaddr_in>.size)
        case AF_INET6:
            length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        default:
            return nil
        }

        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else {
            return nil
        }

        // Link-local addresses carry the interface after a `%`.
        let text = String(cString: host)
        if let index = text.firstIndex(of: "%") {
            return String(text[..<index])
        }
        return text
    }
}
