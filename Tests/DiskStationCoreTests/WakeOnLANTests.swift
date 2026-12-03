import XCTest
@testable import DiskStationCore

final class WakeOnLANTests: XCTestCase {
    func testMagicPacketHasHeaderAndSixteenCopiesOfMAC() throws {
        let mac: [UInt8] = [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        let expected = Array(repeating: UInt8(0xFF), count: 6)
            + Array(repeating: mac, count: 16).flatMap { $0 }
        for input in ["AA:BB:CC:DD:EE:FF", "aa-bb-cc-dd-ee-ff", "aabbccddeeff"] {
            XCTAssertEqual(Array(try WakeOnLAN.magicPacket(for: input)), expected)
        }
    }

    func testBroadcastUsesInterfaceMaskAndRequiresLocalPeer() {
        let subnet = WakeOnLAN.Subnet(local: 0xC0A80181, mask: 0xFFFFFFC0)
        XCTAssertEqual(subnet.broadcast(for: 0xC0A80190), "192.168.1.191")
        XCTAssertEqual(subnet.broadcast(for: nil), "192.168.1.191")
        XCTAssertNil(subnet.broadcast(for: 0xC0A80102))
        XCTAssertNil(WakeOnLAN.Subnet(local: 0xC0A80181, mask: 0xFFFFFFFE).broadcast(for: nil))
    }

    func testRejectsMalformedNetworkSettings() {
        for input in ["", "AA:BB:CC:DD:EE", "AA:BB-CC:DD:EE:FF", "AABBCCDDEEFG"] {
            XCTAssertThrowsError(try WakeOnLAN.magicPacket(for: input))
        }
        XCTAssertThrowsError(try WakeOnLAN.send(macAddress: "AA:BB:CC:DD:EE:FF", broadcastAddress: "nas.local")) {
            guard case WakeOnLAN.WakeError.invalidAddress = $0 else {
                return XCTFail("Expected IPv4 validation, got \($0)")
            }
        }
    }
}
