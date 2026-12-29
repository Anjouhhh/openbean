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

    @Test("Decodes real Pearl White 0x32 frame and guards stale case charging")
    func parsesRealHardwareWhiteAndStaleCaseCharging() throws {
        // Real 75-byte 01/01 frame captured from D3200 fw 04.92 / case 1.2.2 (Pearl White, out of case)
        let rawHex = "09FF00000101014B0001050030342E39323332303030303766316430356231313100F1A3030016A30301312E322E320021212121212132000100000030332E30360000000000000000003F"
        let bytes = stride(from: 0, to: rawHex.count, by: 2).compactMap {
            UInt8(rawHex.dropFirst($0).prefix(2), radix: 16)
        }
        var info = try #require(DeviceInfo(frame: bytes))
        #expect(info.deviceColor == .white)
        #expect(info.micBattery == 60)
        #expect(info.micCharging == false)
        #expect(info.caseBattery == 10)
        #expect(info.caseCharging == true)
        #expect(info.isCaseActivelyCharging == false)

        // Once bean is seated in the case, caseCharging reflects live charging state
        info.micCharging = true
        #expect(info.isCaseActivelyCharging == true)

        // ASCII '1' (0x31) maps to black
        let asciiBlack = try #require(DeviceInfo(frame: Self.makeInfoFrame(color: 0x31, autoPowerOff: 0, autoPowerOffLevel: 0, pickupLED: 0, caseLED: 0)))
        #expect(asciiBlack.deviceColor == .black)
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
