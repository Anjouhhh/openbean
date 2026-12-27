// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import OpenBeanLibrary

@Suite("Wearable 24/7 policies")
struct WearablePoliciesTests {
    @Test("SilentClipPolicy folds only short, empty, unmarked clips")
    func silentClipPolicy() {
        #expect(SilentClipPolicy.isAccidentalBlank(duration: 3.2, transcriptText: "   ", markCount: 0))
        #expect(SilentClipPolicy.isAccidentalBlank(duration: 10.0, transcriptText: "", markCount: 0))
        #expect(!SilentClipPolicy.isAccidentalBlank(duration: 10.1, transcriptText: "", markCount: 0))
        #expect(!SilentClipPolicy.isAccidentalBlank(duration: 3.2, transcriptText: "hi", markCount: 0))
        #expect(!SilentClipPolicy.isAccidentalBlank(duration: 3.2, transcriptText: "", markCount: 1))
    }

    @Test("BatteryHealthPolicy estimates hours and triggers low alerts")
    func batteryHealthPolicy() {
        #expect(BatteryHealthPolicy.estimatedRecordingHours(batteryPercent: nil) == nil)
        #expect(BatteryHealthPolicy.estimatedRecordingHours(batteryPercent: 100) == 8.0)
        #expect(BatteryHealthPolicy.estimatedRecordingHours(batteryPercent: 25) == 2.0)

        #expect(BatteryHealthPolicy.needsLowBatteryAlert(batteryPercent: 20, isCharging: false, isRecording: true))
        #expect(!BatteryHealthPolicy.needsLowBatteryAlert(batteryPercent: 20, isCharging: true, isRecording: true))
        #expect(!BatteryHealthPolicy.needsLowBatteryAlert(batteryPercent: 20, isCharging: false, isRecording: false))
        #expect(BatteryHealthPolicy.needsLowBatteryAlert(batteryPercent: 15, isCharging: false, isRecording: false))
    }

    @Test("ProximityBand maps RSSI thresholds and normalized strength")
    func proximityBand() {
        #expect(ProximityBand(rssi: nil) == .unknown)
        #expect(ProximityBand(rssi: -45) == .withinArm)
        #expect(ProximityBand(rssi: -55) == .withinArm)
        #expect(ProximityBand(rssi: -62) == .nearby)
        #expect(ProximityBand(rssi: -75) == .acrossRoom)
        #expect(ProximityBand(rssi: -90) == .distant)

        #expect(ProximityBand.strength(rssi: nil) == 0)
        #expect(ProximityBand.strength(rssi: -95) == 0)
        #expect(ProximityBand.strength(rssi: -40) == 1)
    }

    @Test("FieldNote trims text and clamps negative offsets")
    func fieldNote() throws {
        let note = FieldNote(offsetSeconds: -4, text: "  Follow up Friday  ")
        #expect(note.offsetSeconds == 0)
        #expect(note.text == "Follow up Friday")
        let data = try JSONEncoder().encode(note)
        let decoded = try JSONDecoder().decode(FieldNote.self, from: data)
        #expect(decoded == note)
    }
}
