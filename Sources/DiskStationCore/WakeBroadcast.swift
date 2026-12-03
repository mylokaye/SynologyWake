import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

extension WakeOnLAN {
    struct Subnet {
        let local: UInt32
        let mask: UInt32

        func broadcast(for peer: UInt32?) -> String? {
            guard mask != 0, ~mask > 1,
                  peer.map({ ($0 & mask) == (local & mask) }) ?? true else { return nil }
            let address = local | ~mask
            return [24, 16, 8, 0].map { String((address >> $0) & 255) }.joined(separator: ".")
        }
    }

    public static func automaticBroadcast(for host: String?) throws -> String {
        let subnets = try activeSubnets()
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = udpSocketType
        var results: UnsafeMutablePointer<addrinfo>?
        if let host, getaddrinfo(host, "9", &hints, &results) == 0, let results {
            defer { freeaddrinfo(results) }
            for entry in sequence(first: results, next: { $0.pointee.ai_next }) {
                let destination = entry.pointee
                guard let address = destination.ai_addr else { continue }
                let socketFD = socket(AF_INET, udpSocketType, 0)
                guard socketFD >= 0 else { continue }
                defer { close(socketFD) }
                // A UDP connect asks the kernel for the route without sending data.
                guard connect(socketFD, address, destination.ai_addrlen) == 0 else { continue }
                var source = sockaddr_in()
                var length = socklen_t(MemoryLayout.size(ofValue: source))
                let result = withUnsafeMutablePointer(to: &source) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getsockname(socketFD, $0, &length)
                    }
                }
                guard result == 0 else { continue }
                let local = UInt32(bigEndian: source.sin_addr.s_addr)
                let peer = ipv4(address)
                if let broadcast = subnets.first(where: { $0.local == local })?.broadcast(for: peer) {
                    return broadcast
                }
            }
            throw WakeError.unknownSubnet
        }
        // Local DNS can disappear with a sleeping NAS. Use a single unambiguous LAN.
        let broadcasts = Set(subnets.compactMap { $0.broadcast(for: nil) })
        guard broadcasts.count == 1, let address = broadcasts.first else { throw WakeError.unknownSubnet }
        return address
    }

    private static func ipv4(_ address: UnsafePointer<sockaddr>) -> UInt32 {
        address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
            UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
        }
    }

    private static func activeSubnets() throws -> [Subnet] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { throw WakeError.unknownSubnet }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { entry in
            let interface = entry.pointee
            let flags = interface.ifa_flags
            guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_BROADCAST) != 0, flags & UInt32(IFF_LOOPBACK) == 0,
                  let address = interface.ifa_addr, address.pointee.sa_family == AF_INET,
                  let mask = interface.ifa_netmask else { return nil }
            return Subnet(local: ipv4(address), mask: ipv4(mask))
        }
    }
}
