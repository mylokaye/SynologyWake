import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum WakeOnLAN {
    #if canImport(Darwin)
    static let udpSocketType = SOCK_DGRAM
    #else
    static let udpSocketType = Int32(SOCK_DGRAM.rawValue)
    #endif

    public enum WakeError: LocalizedError {
        case invalidMAC, invalidAddress, unknownSubnet, sendFailed(Int32)

        public var errorDescription: String? {
            switch self {
            case .invalidMAC:
                return "Enter a MAC address such as AA:BB:CC:DD:EE:FF."
            case .unknownSubnet:
                return "Couldn’t determine the DiskStation’s local broadcast address. Choose Manual in Wake settings."
            case .invalidAddress:
                return "Enter an IPv4 broadcast address such as 255.255.255.255."
            case .sendFailed(let code):
                return "Could not send the wake packet. \(String(cString: strerror(code)))"
            }
        }
    }

    public static func send(macAddress: String, broadcastAddress: String) throws {
        let packet = try magicPacket(for: macAddress)
        try withBroadcastSocket(to: broadcastAddress) { descriptor, address, length in
            let sent = packet.withUnsafeBytes { bytes in
                sendto(descriptor, bytes.baseAddress, bytes.count, 0, address, length)
            }
            if sent < 0 { throw WakeError.sendFailed(errno) }
            guard sent == packet.count else { throw WakeError.sendFailed(EIO) }
        }
    }

    public static func checkBroadcastAccess() throws {
        // Connecting a UDP socket checks local network access without sending a packet.
        try withBroadcastSocket(to: "255.255.255.255") { descriptor, address, length in
            guard connect(descriptor, address, length) == 0 else {
                throw WakeError.sendFailed(errno)
            }
        }
    }

    private static func withBroadcastSocket(
        to broadcastAddress: String,
        _ operation: (Int32, UnsafePointer<sockaddr>, socklen_t) throws -> Void
    ) throws {
        var destination = sockaddr_in()
        #if canImport(Darwin)
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = UInt16(9).bigEndian
        let address = broadcastAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard inet_pton(AF_INET, address, &destination.sin_addr) == 1 else {
            throw WakeError.invalidAddress
        }

        let descriptor = socket(AF_INET, udpSocketType, 0)
        guard descriptor >= 0 else { throw WakeError.sendFailed(errno) }
        defer { close(descriptor) }

        var enabled: Int32 = 1
        guard setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw WakeError.sendFailed(errno)
        }
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        try withUnsafePointer(to: &destination) { address in
            try address.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                try operation(descriptor, $0, length)
            }
        }
    }

    static func magicPacket(for macAddress: String) throws -> Data {
        let input = macAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:[A-Fa-f0-9]{12}|(?:[A-Fa-f0-9]{2}:){5}[A-Fa-f0-9]{2}|(?:[A-Fa-f0-9]{2}-){5}[A-Fa-f0-9]{2})$"#
        guard input.range(of: pattern, options: .regularExpression) != nil else {
            throw WakeError.invalidMAC
        }
        let hex = Array(input.filter { $0 != ":" && $0 != "-" })
        let bytes = stride(from: 0, to: 12, by: 2).compactMap { index in
            UInt8(String(hex[index...index + 1]), radix: 16)
        }
        return Data(Array(repeating: UInt8(0xff), count: 6) + Array(repeating: bytes, count: 16).flatMap { $0 })
    }
}
