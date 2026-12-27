// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import OpenBeanKit

@Suite("DeviceInfo 5-byte config & FindMy command")
struct DeviceInfoConfigTests {
    private static func makeInfoFrame(
        color: UInt8,
        autoPowerOff: UInt8,
        autoPowerOffLevel: UInt8,
        pickupLED: UInt8,
        caseLED: UInt8,
        recording: UInt8 = 0,
        wifiFW: String = "01.02"
    ) -> [UInt8] {
        var payload: [UInt8] = [0] // connectStatus
        payload += [8, 0] // micBattery 90%, not charging
        payload += Array("04.82".utf8)
        var serial = Array("sn1234567890abcd".utf8)
        serial.append(contentsOf: Array(repeating: 0, count: max(0, 16 - serial.count)))
        payload += Array(serial.prefix(16))
        payload += u32le(1024 * 1024) // totalKB
        payload += u32le(512 * 1024)  // freeKB
        payload += [0] // caseCharging
        payload += Array("01.01".utf8) // caseFirmware
        payload += [7] // caseBattery 80%
        payload += [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF] // caseMac
        payload += [color, autoPowerOff, autoPowerOffLevel, pickupLED, caseLED]
        payload += [recording]
        payload += Array(wifiFW.utf8)
        return Frame.encode(type: 0x01, id: 0x01, payload: payload)
    }

    @Test("Parses Pearl White config block accurately")
    func parsesPearlWhiteConfig() throws {
        let frame = Self.makeInfoFrame(color: 1, autoPowerOff: 1, autoPowerOffLevel: 2, pickupLED: 0, caseLED: 1, recording: 1)
        let info = try #require(DeviceInfo(frame: frame))
        #expect(info.deviceColor == .white)
        #expect(info.autoPowerOffEnabled == true)
        #expect(info.autoPowerOffLevel == 2)
        #expect(info.pickupIndicatorOn == false)
        #expect(info.caseIndicatorOn == true)
        #expect(info.recording == true)
        #expect(info.wifiFirmware == "01.02")
    }

    @Test("Parses Obsidian Black and unknown colors")
    func parsesBlackAndOtherColors() throws {
        let black = try #require(DeviceInfo(frame: Self.makeInfoFrame(color: 0, autoPowerOff: 0, autoPowerOffLevel: 0, pickupLED: 1, caseLED: 0)))
        #expect(black.deviceColor == .black)
        #expect(black.autoPowerOffEnabled == false)
        #expect(black.autoPowerOffLevel == 0)
        #expect(black.pickupIndicatorOn == true)
        #expect(black.caseIndicatorOn == false)

        let custom = try #require(DeviceInfo(frame: Self.makeInfoFrame(color: 5, autoPowerOff: 1, autoPowerOffLevel: 3, pickupLED: 1, caseLED: 1)))
        #expect(custom.deviceColor == .other(5))
        #expect(custom.deviceColor?.rawValue == 5)
    }

    @Test("Encodes FindMy 10/A2 command frame")
    func encodesFindMy() {
        let on = Cmd.setFindMy(true)
        #expect(Array(on.prefix(5)) == Frame.txMagic)
        #expect(on[5] == 0x10)
        #expect(on[6] == 0xA2)
        #expect(on[9] == 0x01)
        #expect(on.last == Frame.checksum(on[..<(on.count - 1)]))

        let off = Cmd.setFindMy(false)
        #expect(Array(off.prefix(5)) == Frame.txMagic)
        #expect(off[5] == 0x10)
        #expect(off[6] == 0xA2)
        #expect(off[9] == 0x00)
        #expect(off.last == Frame.checksum(off[..<(off.count - 1)]))
    }
}
