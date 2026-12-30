// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Pure slot arithmetic for the day speech wave (`SpeechWave`) and the three-part day glyph (`DayGlyph`).
///
/// ## How bar levels are computed
/// - **Day wave slots (15 minutes = 900 s each):**
///   - Transcribed speech: `speechSeconds` is the merged duration of speech spans clipped to `[slot.start, slot.end)`.
///     Untranscribed local recordings without spans estimate speech at `0.6 × overlap`.
///     Level is `0` when `speechSeconds <= 0` (drawn as a quiet dot), otherwise:
///     `max(0.16, sqrt(min(speechSeconds / 660.0, 1.0)))`.
///     The square-root curve keeps short 30–60 s utterances clearly visible (~0.21–0.30) while saturating at `1.0`
///     around 11 minutes of spoken audio inside a 15-minute slot.
///   - Still on recorder (no spans): level is `0.18 + 0.24 * sqrt(min(overlap / slotDuration, 1.0))` (`0.18…0.42`),
///     drawn in the quiet colour so unsynced audio stays visually subordinate to transcribed speech yet reflects duration.
///   - Recording in progress: level is `max(0.35, slotLevel(forSpeechSeconds: overlap))`, drawn in `signal` colour so
///     the live bar is immediately visible from the first seconds and grows as the slot fills.
///   - Future slots (`slot.start > now`) and silent past slots have level `0`.
///
/// - **Three-part DayGlyph (morning < 12:00, afternoon 12:00–18:00, evening >= 18:00):**
///   - Each part sums merged speech seconds clipped to that part's interval within the logical day
///     (untranscribed weighted `0.6×`, still-on-recorder weighted `0.35×`, active recording `1.0×`).
///   - Level is `0` when empty (drawn as a dot), otherwise `max(0.22, sqrt(min(seconds / 3600.0, 1.0)))`,
///     reaching full height at 60 minutes of speech in that part of the day.
public enum DaySpeech {
    public static let slotDuration: TimeInterval = 15 * 60
    public static let defaultStartHour = 7
    public static let defaultEndHour = 22
    public static let fullSlotSpeechSeconds: Double = 660
    public static let fullPartSpeechSeconds: Double = 3600

    public struct Span: Sendable, Hashable {
        public var start: Double
        public var end: Double

        public init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }
    }

    public enum RecordingState: Sendable, Hashable {
        /// Downloaded and transcribed (`speechSpans` holds the speech intervals; empty means silent).
        case transcribed
        /// Downloaded locally, waiting for transcription (no spans yet).
        case untranscribed
        /// Still on the recorder, not yet downloaded (no spans yet).
        case onRecorder
        /// Actively recording right now.
        case recording
    }

    public struct RecordingInput: Sendable, Hashable {
        public var start: Date
        public var duration: TimeInterval
        public var speechSpans: [Span]
        public var marks: [Double]
        public var state: RecordingState

        public init(
            start: Date,
            duration: TimeInterval,
            speechSpans: [Span] = [],
            marks: [Double] = [],
            state: RecordingState = .transcribed
        ) {
            self.start = start
            self.duration = duration
            self.speechSpans = speechSpans
            self.marks = marks
            self.state = state
        }
    }

    public enum SlotState: Sendable, Hashable {
        case quiet
        case speech
        case onRecorder
        case recording
        case future
    }

    public struct Slot: Sendable, Hashable {
        public var start: Date
        public var end: Date
        public var speechSeconds: Double
        public var level: Double
        public var state: SlotState
        public var markCount: Int

        public var hasMark: Bool { markCount > 0 }

        public init(
            start: Date,
            end: Date,
            speechSeconds: Double,
            level: Double,
            state: SlotState,
            markCount: Int
        ) {
            self.start = start
            self.end = end
            self.speechSeconds = speechSeconds
            self.level = level
            self.state = state
            self.markCount = markCount
        }
    }

    public struct HourLabel: Sendable, Hashable {
        public var hour: Int
        public var text: String
        public var fraction: Double

        public init(hour: Int, text: String, fraction: Double) {
            self.hour = hour
            self.text = text
            self.fraction = fraction
        }
    }

    public struct Wave: Sendable, Hashable {
        public var start: Date
        public var end: Date
        public var slotDuration: TimeInterval
        public var slots: [Slot]
        public var currentSlotIndex: Int?
        public var hourLabels: [HourLabel]

        public var hasActivity: Bool {
            slots.contains { $0.state == .speech || $0.state == .onRecorder || $0.state == .recording }
        }

        public var totalMarks: Int {
            slots.reduce(0) { $0 + $1.markCount }
        }

        public func date(atFraction fraction: Double) -> Date {
            let clamped = min(max(fraction, 0), 1)
            return start.addingTimeInterval(end.timeIntervalSince(start) * clamped)
        }

        public func slotIndex(for date: Date) -> Int? {
            guard !slots.isEmpty, date >= start, date < end else { return nil }
            let idx = Int(date.timeIntervalSince(start) / slotDuration)
            return min(max(idx, 0), slots.count - 1)
        }

        public func slotRange(from startDate: Date, to endDate: Date) -> ClosedRange<Int>? {
            guard !slots.isEmpty else { return nil }
            let lo = max(startDate, start)
            let hi = min(max(endDate, startDate), end)
            guard hi > start, lo < end else { return nil }
            let first = min(max(Int(lo.timeIntervalSince(start) / slotDuration), 0), slots.count - 1)
            let lastTime = hi > lo ? hi.addingTimeInterval(-0.001) : lo
            let last = min(max(Int(lastTime.timeIntervalSince(start) / slotDuration), first), slots.count - 1)
            return first...last
        }
    }

    public struct GlyphLevels: Sendable, Hashable {
        public var morning: Double
        public var afternoon: Double
        public var evening: Double

        public init(morning: Double = 0, afternoon: Double = 0, evening: Double = 0) {
            self.morning = morning
            self.afternoon = afternoon
            self.evening = evening
        }

        public var values: [Double] { [morning, afternoon, evening] }
        public var isEmpty: Bool { morning <= 0 && afternoon <= 0 && evening <= 0 }
    }

    // MARK: - Public API

    /// Produces the 15-minute slot wave for `day` (bounded by `boundary`, defaulting to 07:00–22:00
    /// and widening to whole hours when recordings fall outside that window).
    public static func wave(
        for recordings: [RecordingInput],
        on day: Date,
        boundary: DayBoundary,
        now: Date = Date()
    ) -> Wave {
        let dayInterval = boundary.interval(of: day)
        let collected = collect(recordings: recordings, in: dayInterval, now: now)
        let (windowStart, windowEnd) = computeWindow(
            day: day,
            dayInterval: dayInterval,
            collected: collected,
            calendar: boundary.calendar
        )

        var slots: [Slot] = []
        var cursor = windowStart
        var currentSlotIndex: Int?

        while cursor < windowEnd {
            let next = min(cursor.addingTimeInterval(slotDuration), windowEnd)
            let slotLen = next.timeIntervalSince(cursor)
            let index = slots.count
            if now >= cursor && now < next {
                currentSlotIndex = index
            }

            let recOverlap = overlapDuration(collected.recording, in: (cursor, next))
            let speechOverlap = overlapDuration(collected.speech, in: (cursor, next))
            let untransOverlap = overlapDuration(collected.untranscribed, in: (cursor, next))
            let onDeviceOverlap = overlapDuration(collected.onRecorder, in: (cursor, next))
            let marks = collected.marks.reduce(0) { $0 + (($1 >= cursor && $1 < next) ? 1 : 0) }

            let state: SlotState
            let speechSeconds: Double
            let level: Double

            if recOverlap > 0 {
                state = .recording
                speechSeconds = min(slotLen, max(speechOverlap, recOverlap))
                level = max(0.35, slotLevel(forSpeechSeconds: speechSeconds))
            } else if speechOverlap > 0 || untransOverlap > 0 {
                state = .speech
                speechSeconds = min(slotLen, speechOverlap + untransOverlap * 0.6)
                level = slotLevel(forSpeechSeconds: speechSeconds)
            } else if onDeviceOverlap > 0 {
                state = .onRecorder
                speechSeconds = onDeviceOverlap
                level = onRecorderSlotLevel(forOverlapSeconds: onDeviceOverlap, slotDuration: slotLen)
            } else if cursor > now {
                state = .future
                speechSeconds = 0
                level = 0
            } else {
                state = .quiet
                speechSeconds = 0
                level = 0
            }

            slots.append(Slot(
                start: cursor,
                end: next,
                speechSeconds: speechSeconds,
                level: level,
                state: state,
                markCount: marks
            ))
            cursor = next
        }

        let labels = buildHourLabels(start: windowStart, end: windowEnd, calendar: boundary.calendar)
        return Wave(
            start: windowStart,
            end: windowEnd,
            slotDuration: slotDuration,
            slots: slots,
            currentSlotIndex: currentSlotIndex,
            hourLabels: labels
        )
    }

    /// Produces the three-bar `DayGlyph` levels for `day`: morning (before 12:00), afternoon (12:00–18:00),
    /// and evening (18:00 through the end of the logical day, including post-midnight speech before `startHour`).
    public static func glyphLevels(
        for recordings: [RecordingInput],
        on day: Date,
        boundary: DayBoundary,
        now: Date = Date()
    ) -> GlyphLevels {
        let dayInterval = boundary.interval(of: day)
        let collected = collect(recordings: recordings, in: dayInterval, now: now)
        let d0 = boundary.calendar.startOfDay(for: day)

        let noon = clamp(
            hourDate(on: d0, hour: 12, calendar: boundary.calendar),
            min: dayInterval.start,
            max: dayInterval.end
        )
        let sixPM = clamp(
            hourDate(on: d0, hour: 18, calendar: boundary.calendar),
            min: noon,
            max: dayInterval.end
        )

        func partSeconds(_ lo: Date, _ hi: Date) -> Double {
            guard hi > lo else { return 0 }
            let range = (lo, hi)
            let s = overlapDuration(collected.speech, in: range)
            let u = overlapDuration(collected.untranscribed, in: range) * 0.6
            let d = overlapDuration(collected.onRecorder, in: range) * 0.35
            let r = overlapDuration(collected.recording, in: range)
            return min(hi.timeIntervalSince(lo), s + u + d + r)
        }

        return GlyphLevels(
            morning: partLevel(forSpeechSeconds: partSeconds(dayInterval.start, noon)),
            afternoon: partLevel(forSpeechSeconds: partSeconds(noon, sixPM)),
            evening: partLevel(forSpeechSeconds: partSeconds(sixPM, dayInterval.end))
        )
    }

    // MARK: - Level Curves

    public static func slotLevel(forSpeechSeconds seconds: Double) -> Double {
        guard seconds > 0, seconds.isFinite else { return 0 }
        let ratio = min(seconds / fullSlotSpeechSeconds, 1.0)
        return max(0.16, sqrt(ratio))
    }

    public static func onRecorderSlotLevel(forOverlapSeconds overlap: Double, slotDuration: Double = DaySpeech.slotDuration) -> Double {
        guard overlap > 0, overlap.isFinite, slotDuration > 0 else { return 0 }
        let ratio = min(overlap / slotDuration, 1.0)
        return 0.18 + 0.24 * sqrt(ratio)
    }

    public static func partLevel(forSpeechSeconds seconds: Double) -> Double {
        guard seconds > 0, seconds.isFinite else { return 0 }
        let ratio = min(seconds / fullPartSpeechSeconds, 1.0)
        return max(0.22, sqrt(ratio))
    }

    // MARK: - Internal Geometry

    private struct Collected {
        var speech: [(Date, Date)]
        var untranscribed: [(Date, Date)]
        var onRecorder: [(Date, Date)]
        var recording: [(Date, Date)]
        var marks: [Date]
        var earliestActivity: Date?
        var latestActivity: Date?
    }

    private static func collect(
        recordings: [RecordingInput],
        in dayInterval: DateInterval,
        now: Date
    ) -> Collected {
        var speech: [(Date, Date)] = []
        var untranscribed: [(Date, Date)] = []
        var onRecorder: [(Date, Date)] = []
        var activeRec: [(Date, Date)] = []
        var marks: [Date] = []
        var earliest: Date?
        var latest: Date?

        func noteRange(_ lo: Date, _ hi: Date) {
            guard hi > lo else { return }
            earliest = earliest.map { min($0, lo) } ?? lo
            latest = latest.map { max($0, hi) } ?? hi
        }

        func notePoint(_ date: Date) {
            earliest = earliest.map { min($0, date) } ?? date
            latest = latest.map { max($0, date.addingTimeInterval(1)) } ?? date.addingTimeInterval(1)
        }

        let dayStart = dayInterval.start
        let dayEnd = dayInterval.end

        for r in recordings {
            let safeDuration = (r.duration.isFinite && r.duration > 0) ? r.duration : 0
            let rawEnd: Date
            switch r.state {
            case .recording:
                let byDuration = r.start.addingTimeInterval(safeDuration)
                rawEnd = max(byDuration, now > r.start ? now : byDuration)
            case .transcribed:
                if safeDuration > 0 {
                    rawEnd = r.start.addingTimeInterval(safeDuration)
                } else {
                    let maxSpanEnd = r.speechSpans.compactMap { $0.end.isFinite ? $0.end : nil }.max() ?? 0
                    rawEnd = r.start.addingTimeInterval(max(0, maxSpanEnd))
                }
            case .untranscribed, .onRecorder:
                rawEnd = r.start.addingTimeInterval(safeDuration)
            }

            // Collect marks within this logical day
            for m in r.marks where m.isFinite && m >= 0 {
                let wall = r.start.addingTimeInterval(m)
                if wall >= dayStart && wall < dayEnd {
                    marks.append(wall)
                    notePoint(wall)
                }
            }

            guard rawEnd > dayStart, r.start < dayEnd else { continue }
            let clippedStart = max(r.start, dayStart)
            let clippedEnd = min(rawEnd, dayEnd)
            guard clippedEnd > clippedStart else { continue }

            switch r.state {
            case .transcribed:
                for span in r.speechSpans {
                    guard span.start.isFinite, span.end.isFinite else { continue }
                    let s = max(0, span.start)
                    let e = safeDuration > 0 ? min(span.end, safeDuration) : span.end
                    guard e > s else { continue }
                    let absStart = max(r.start.addingTimeInterval(s), dayStart)
                    let absEnd = min(r.start.addingTimeInterval(e), dayEnd)
                    guard absEnd > absStart else { continue }
                    speech.append((absStart, absEnd))
                    noteRange(absStart, absEnd)
                }
            case .untranscribed:
                untranscribed.append((clippedStart, clippedEnd))
                noteRange(clippedStart, clippedEnd)
            case .onRecorder:
                onRecorder.append((clippedStart, clippedEnd))
                noteRange(clippedStart, clippedEnd)
            case .recording:
                activeRec.append((clippedStart, clippedEnd))
                noteRange(clippedStart, clippedEnd)
            }
        }

        return Collected(
            speech: mergeIntervals(speech),
            untranscribed: mergeIntervals(untranscribed),
            onRecorder: mergeIntervals(onRecorder),
            recording: mergeIntervals(activeRec),
            marks: marks.sorted(),
            earliestActivity: earliest,
            latestActivity: latest
        )
    }

    private static func computeWindow(
        day: Date,
        dayInterval: DateInterval,
        collected: Collected,
        calendar: Calendar
    ) -> (Date, Date) {
        let d0 = calendar.startOfDay(for: day)
        var winStart = clamp(
            hourDate(on: d0, hour: defaultStartHour, calendar: calendar),
            min: dayInterval.start,
            max: dayInterval.end
        )
        var winEnd = clamp(
            hourDate(on: d0, hour: defaultEndHour, calendar: calendar),
            min: dayInterval.start,
            max: dayInterval.end
        )
        if winStart >= winEnd {
            winStart = dayInterval.start
            winEnd = dayInterval.end
        }

        if let lo = collected.earliestActivity {
            let floored = floorToHour(lo, calendar: calendar)
            winStart = max(dayInterval.start, min(winStart, floored))
        }
        if let hi = collected.latestActivity {
            let ceiled = ceilToHour(hi, calendar: calendar)
            winEnd = min(dayInterval.end, max(winEnd, ceiled))
        }

        return (winStart, winEnd)
    }

    private static func buildHourLabels(start: Date, end: Date, calendar: Calendar) -> [HourLabel] {
        let totalSeconds = end.timeIntervalSince(start)
        guard totalSeconds > 0 else { return [] }
        let totalHours = Int((totalSeconds / 3600).rounded())
        let step = totalHours <= 18 ? 3 : 4

        var labels: [HourLabel] = []
        var offsetHours = 0
        while offsetHours <= totalHours {
            let d = start.addingTimeInterval(Double(offsetHours) * 3600)
            let clampedDate = min(d, end)
            let hour = calendar.component(.hour, from: clampedDate)
            let fraction = clampedDate.timeIntervalSince(start) / totalSeconds
            labels.append(HourLabel(hour: hour, text: "\(hour)", fraction: fraction))
            offsetHours += step
        }

        // Ensure the final boundary hour is labeled when totalHours isn't a multiple of step,
        // unless the previous label is very close (< 1.5 hours away).
        if let last = labels.last, last.fraction < 0.999 {
            let remainingHours = (1.0 - last.fraction) * Double(totalHours)
            if remainingHours >= 1.5 {
                let endHour = calendar.component(.hour, from: end)
                labels.append(HourLabel(hour: endHour, text: "\(endHour)", fraction: 1.0))
            }
        }
        return labels
    }

    private static func mergeIntervals(_ intervals: [(Date, Date)]) -> [(Date, Date)] {
        let valid = intervals.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
        guard var current = valid.first else { return [] }
        var out: [(Date, Date)] = []
        for next in valid.dropFirst() {
            if next.0 <= current.1 {
                current.1 = max(current.1, next.1)
            } else {
                out.append(current)
                current = next
            }
        }
        out.append(current)
        return out
    }

    private static func overlapDuration(_ merged: [(Date, Date)], in range: (Date, Date)) -> Double {
        var total = 0.0
        for (s, e) in merged {
            if e <= range.0 { continue }
            if s >= range.1 { break }
            let lo = max(s, range.0)
            let hi = min(e, range.1)
            if hi > lo { total += hi.timeIntervalSince(lo) }
        }
        return total
    }

    private static func hourDate(on dayStart: Date, hour: Int, calendar: Calendar) -> Date {
        calendar.date(
            bySettingHour: hour,
            minute: 0,
            second: 0,
            of: dayStart,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        ) ?? dayStart.addingTimeInterval(Double(hour) * 3600)
    }

    private static func floorToHour(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .hour, for: date)?.start ?? date
    }

    private static func ceilToHour(_ date: Date, calendar: Calendar) -> Date {
        guard let interval = calendar.dateInterval(of: .hour, for: date) else { return date }
        return date == interval.start ? date : interval.end
    }

    private static func clamp(_ d: Date, min lo: Date, max hi: Date) -> Date {
        min(max(d, lo), hi)
    }
}
