// SPDX-License-Identifier: Apache-2.0

@testable import OpenBeanLibrary
import XCTest

final class DaySpeechTests: XCTestCase {
    private func shanghaiCalendar() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }

    private func date(_ c: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ sec: Int = 0) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: sec))!
    }

    func testEmptyPastDayHasSixtyQuietSlotsAndStandardHours() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 24, 0)
        let now = date(c, 2026, 12, 25, 10)

        let wave = DaySpeech.wave(for: [], on: day, boundary: boundary, now: now)

        XCTAssertEqual(wave.start, date(c, 2026, 12, 24, 7))
        XCTAssertEqual(wave.end, date(c, 2026, 12, 24, 22))
        XCTAssertEqual(wave.slots.count, 60)
        XCTAssertFalse(wave.hasActivity)
        XCTAssertNil(wave.currentSlotIndex)
        XCTAssertTrue(wave.slots.allSatisfy { $0.state == .quiet && $0.level == 0 && !$0.hasMark })
        XCTAssertEqual(wave.hourLabels.map(\.text), ["7", "10", "13", "16", "19", "22"])

        let glyph = DaySpeech.glyphLevels(for: [], on: day, boundary: boundary, now: now)
        XCTAssertTrue(glyph.isEmpty)
        XCTAssertEqual(glyph.values, [0, 0, 0])
    }

    func testFutureSlotsAndCurrentSlotIndexOnToday() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 25, 0)
        let now = date(c, 2026, 12, 25, 8, 20)

        let wave = DaySpeech.wave(for: [], on: day, boundary: boundary, now: now)

        // 07:00, 07:15, 07:30, 07:45, 08:00, 08:15 -> slot 5 contains 08:20
        XCTAssertEqual(wave.currentSlotIndex, 5)
        for i in 0...5 {
            XCTAssertEqual(wave.slots[i].state, .quiet, "slot \(i) should be quiet")
        }
        for i in 6..<60 {
            XCTAssertEqual(wave.slots[i].state, .future, "slot \(i) should be future")
            XCTAssertEqual(wave.slots[i].level, 0)
        }
    }

    func testClippingAtSlotEdgesAndMergedOverlappingSpans() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 24, 0)
        let now = date(c, 2026, 12, 24, 21)

        // Recording starts at 10:10, one span crosses 10:15 edge (10:10..10:20 = 5 min in 10:00 slot, 5 min in 10:15 slot),
        // plus an overlapping span (10:12..10:17) that must not double-count.
        let rec = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 24, 10, 10),
            duration: 900,
            speechSpans: [
                .init(start: 0, end: 600),
                .init(start: 120, end: 420),
            ],
            marks: [30, 330], // 10:10:30 (slot 12) and 10:15:30 (slot 13)
            state: .transcribed
        )

        let wave = DaySpeech.wave(for: [rec], on: day, boundary: boundary, now: now)
        let slot1000 = wave.slots[12] // 10:00–10:15
        let slot1015 = wave.slots[13] // 10:15–10:30

        XCTAssertEqual(slot1000.state, .speech)
        XCTAssertEqual(slot1000.speechSeconds, 300, accuracy: 0.01)
        XCTAssertEqual(slot1000.level, DaySpeech.slotLevel(forSpeechSeconds: 300), accuracy: 0.001)
        XCTAssertEqual(slot1000.markCount, 1)

        XCTAssertEqual(slot1015.state, .speech)
        XCTAssertEqual(slot1015.speechSeconds, 300, accuracy: 0.01)
        XCTAssertEqual(slot1015.markCount, 1)

        XCTAssertEqual(wave.slots[11].state, .quiet)
        XCTAssertEqual(wave.slots[14].state, .quiet)
    }

    func testWidensRangeEarlyAndLateToWholeHours() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 24, 0)
        let now = date(c, 2026, 12, 25, 9)

        let early = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 24, 5, 40),
            duration: 600,
            speechSpans: [.init(start: 0, end: 400)],
            state: .transcribed
        )
        let late = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 24, 22, 10),
            duration: 900,
            speechSpans: [.init(start: 0, end: 600)],
            state: .transcribed
        )

        let wave = DaySpeech.wave(for: [early, late], on: day, boundary: boundary, now: now)

        // 05:40 floors to 05:00; 22:20 ceils to 23:00 -> 18 hours = 72 slots
        XCTAssertEqual(wave.start, date(c, 2026, 12, 24, 5))
        XCTAssertEqual(wave.end, date(c, 2026, 12, 24, 23))
        XCTAssertEqual(wave.slots.count, 72)
        XCTAssertEqual(wave.hourLabels.first?.text, "5")
        XCTAssertEqual(wave.hourLabels.last?.text, "23")
    }

    func testRecordingCrossingMidnightStaysInSameLogicalDay() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 24, 0)
        let now = date(c, 2026, 12, 25, 10)

        // 23:30 on Dec 24 to 01:20 on Dec 25 (with startHour = 4, entirely in Dec 24's logical day)
        let rec = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 24, 23, 30),
            duration: 6600,
            speechSpans: [.init(start: 0, end: 6600)],
            marks: [5400], // 01:00 on Dec 25
            state: .transcribed
        )

        let wave = DaySpeech.wave(for: [rec], on: day, boundary: boundary, now: now)

        // Widens from 07:00 to 02:00 next day = 19 hours = 76 slots
        XCTAssertEqual(wave.start, date(c, 2026, 12, 24, 7))
        XCTAssertEqual(wave.end, date(c, 2026, 12, 25, 2))
        XCTAssertEqual(wave.slots.count, 76)
        XCTAssertEqual(wave.totalMarks, 1)

        // Slot at 01:00 on Dec 25 (index 72) has the mark and speech
        let idx = wave.slotIndex(for: date(c, 2026, 12, 25, 1, 0))!
        XCTAssertEqual(wave.slots[idx].state, .speech)
        XCTAssertEqual(wave.slots[idx].markCount, 1)

        // All of this late-night speech counts in Dec 24's evening glyph
        let glyph = DaySpeech.glyphLevels(for: [rec], on: day, boundary: boundary, now: now)
        XCTAssertEqual(glyph.morning, 0)
        XCTAssertEqual(glyph.afternoon, 0)
        XCTAssertEqual(glyph.evening, 1.0, accuracy: 0.001)
    }

    func testRecordingCrossingDayBoundaryClipsToEachDay() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let dec24 = date(c, 2026, 12, 24, 0)
        let dec25 = date(c, 2026, 12, 25, 0)
        let now = date(c, 2026, 12, 25, 12)

        // 03:30 to 04:30 on Dec 25 crosses the 04:00 boundary between Dec 24 and Dec 25
        let rec = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 25, 3, 30),
            duration: 3600,
            speechSpans: [.init(start: 0, end: 3600)],
            marks: [600, 2400], // 03:40 (Dec 24) and 04:10 (Dec 25)
            state: .transcribed
        )

        let wave24 = DaySpeech.wave(for: [rec], on: dec24, boundary: boundary, now: now)
        XCTAssertEqual(wave24.end, date(c, 2026, 12, 25, 4))
        XCTAssertEqual(wave24.totalMarks, 1)
        let speech24 = wave24.slots.reduce(0.0) { $0 + $1.speechSeconds }
        XCTAssertEqual(speech24, 1800, accuracy: 0.01)

        let wave25 = DaySpeech.wave(for: [rec], on: dec25, boundary: boundary, now: now)
        XCTAssertEqual(wave25.start, date(c, 2026, 12, 25, 4))
        XCTAssertEqual(wave25.totalMarks, 1)
        let speech25 = wave25.slots.reduce(0.0) { $0 + $1.speechSeconds }
        XCTAssertEqual(speech25, 1800, accuracy: 0.01)
    }

    func testOnRecorderWithoutSpansAndCurrentRecordingPriority() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 24, 0)
        let now = date(c, 2026, 12, 24, 14, 52)

        let onDevice = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 24, 13, 0),
            duration: 18 * 60, // 13:00–13:18 -> 15 min in slot 24, 3 min in slot 25
            state: .onRecorder
        )
        let live = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 24, 14, 30),
            duration: 0, // derives end from `now` = 14:52
            state: .recording
        )

        let wave = DaySpeech.wave(for: [onDevice, live], on: day, boundary: boundary, now: now)

        // 13:00 (slot 24) and 13:15 (slot 25): onRecorder, proportional levels
        XCTAssertEqual(wave.slots[24].state, .onRecorder)
        XCTAssertEqual(wave.slots[25].state, .onRecorder)
        XCTAssertGreaterThan(wave.slots[24].level, wave.slots[25].level)
        XCTAssertGreaterThanOrEqual(wave.slots[25].level, 0.18)
        XCTAssertLessThanOrEqual(wave.slots[24].level, 0.43)

        // 14:30 (slot 30) and 14:45 (slot 31): recording in signal state
        XCTAssertEqual(wave.slots[30].state, .recording)
        XCTAssertEqual(wave.slots[31].state, .recording)
        XCTAssertGreaterThanOrEqual(wave.slots[31].level, 0.35)

        // 15:00 onwards (slot 32+): future
        XCTAssertEqual(wave.slots[32].state, .future)
    }

    func testThreePartDayGlyphClipsAcrossNoonAndSixPM() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 24, 0)
        let now = date(c, 2026, 12, 24, 21)

        // 11:30–12:30 (30 min morning, 30 min afternoon); nothing in evening
        let midday = DaySpeech.RecordingInput(
            start: date(c, 2026, 12, 24, 11, 30),
            duration: 3600,
            speechSpans: [.init(start: 0, end: 3600)],
            state: .transcribed
        )

        let glyph = DaySpeech.glyphLevels(for: [midday], on: day, boundary: boundary, now: now)
        let expectedHalfHour = DaySpeech.partLevel(forSpeechSeconds: 1800)

        XCTAssertEqual(glyph.morning, expectedHalfHour, accuracy: 0.001)
        XCTAssertEqual(glyph.afternoon, expectedHalfHour, accuracy: 0.001)
        XCTAssertEqual(glyph.evening, 0)
    }

    func testSlotRangeMapsConversationInterval() {
        let c = shanghaiCalendar()
        let boundary = DayBoundary(startHour: 4, calendar: c)
        let day = date(c, 2026, 12, 24, 0)
        let now = date(c, 2026, 12, 24, 21)
        let wave = DaySpeech.wave(for: [], on: day, boundary: boundary, now: now)

        // 10:00–10:58 covers slots 12, 13, 14, 15
        let range = wave.slotRange(
            from: date(c, 2026, 12, 24, 10, 0),
            to: date(c, 2026, 12, 24, 10, 58)
        )
        XCTAssertEqual(range, 12...15)
    }
}
