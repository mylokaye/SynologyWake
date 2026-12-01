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
