// SPDX-License-Identifier: Apache-2.0

import AppKit
import Foundation
import OpenBeanLibrary

/// Formats clean, structured Markdown for pasting into AI assistants (Claude, ChatGPT, Cursor, Notion).
@MainActor
enum ContextExporter {
    @discardableResult
    static func copy(_ text: String) -> Int {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return text.count
    }

    static func exportRecording(_ recording: Recording, library: LibraryStore) -> String {
        var lines: [String] = []
        lines.append("# \(recording.displayTitle)")
        lines.append("")
        lines.append("- Date: \(recording.start.formatted(date: .complete, time: .shortened))")
        lines.append("- Duration: \(LibraryStore.clock(recording.duration))")
        lines.append("")

        if let summary = library.notes.cachedSummary(recording.id) ?? library.notes.summary(recording.id) {
            if !summary.summary.isEmpty {
                lines.append("## Summary")
                lines.append(summary.summary)
                lines.append("")
            }
            if !summary.keyPoints.isEmpty {
                lines.append("## Key Points")
                for p in summary.keyPoints { lines.append("- \(p)") }
                lines.append("")
            }
            if !summary.actionItems.isEmpty {
                lines.append("## To-Dos")
                for item in summary.actionItems {
                    let check = library.notes.isDone(recording.id, item) ? "x" : " "
                    lines.append("- [\(check)] \(item)")
                }
                lines.append("")
            }
        }

        let marks = library.marks(recording.id)
        if !marks.isEmpty {
            lines.append("## Marked Moments")
            for m in marks { lines.append("- \(LibraryStore.clock(m))") }
            lines.append("")
        }

        let fieldNotes = library.fieldNotes(recording.id)
        if !fieldNotes.isEmpty {
            lines.append("## Field Notes")
            for note in fieldNotes {
                lines.append("- [\(LibraryStore.clock(note.offsetSeconds))] \(note.text)")
            }
            lines.append("")
        }

        let segs = library.transcript(recording.id)
        let shown = library.readingLines(recording.id)
        if !segs.isEmpty {
            lines.append("## Transcript")
            for (i, seg) in segs.enumerated() {
                let text = i < shown.count ? shown[i] : seg.text
                guard !text.isEmpty else { continue }
                let speaker = (library.speakers.showsMarks && seg.isWearer == true) ? "Me: " : ""
                lines.append("[\(LibraryStore.clock(seg.start))] \(speaker)\(text)")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    static func exportDay(day: Date, digest: DayDigest, library: LibraryStore) -> String {
        var lines: [String] = []
        let dateStr = day.formatted(.dateTime.year().month().day().weekday(.wide))
        lines.append("# OpenBean · \(dateStr)")
        lines.append("")

        if let diary = library.notes.diary.day(day)?.diary {
            if let overview = diary.overview, !overview.isEmpty {
                lines.append("## Daily Summary")
                lines.append(overview)
                lines.append("")
            }
            if !diary.decisions.isEmpty {
                lines.append("## Key Decisions")
                for d in diary.decisions { lines.append("- \(d.text)") }
                lines.append("")
            }
            if !diary.highlights.isEmpty {
                lines.append("## Highlights")
                for h in diary.highlights { lines.append("- \(h.text)") }
                lines.append("")
            }
        }

        let todos = TodayTodos.items(digest, library: library)
        if !todos.isEmpty {
            lines.append("## To-Dos")
            for it in todos {
                let check = library.notes.isDone(it.recording.id, it.text) ? "x" : " "
                lines.append("- [\(check)] \(it.text) (\(it.source))")
            }
            lines.append("")
        }

        var markLines: [String] = []
        for r in digest.recordings {
            for m in library.marks(r.id) {
                markLines.append("- [\(r.displayTitle) @ \(LibraryStore.clock(m))]")
            }
        }
        if !markLines.isEmpty {
            lines.append("## Marked Moments")
            lines += markLines
            lines.append("")
        }

        if !digest.recordings.isEmpty {
            lines.append("## Recordings (\(digest.recordings.count))")
            lines.append("")
            for r in digest.recordings {
                lines.append("### \(r.displayTitle) (\(r.start.formatted(date: .omitted, time: .shortened)) · \(LibraryStore.clock(r.duration)))")
                if let s = library.notes.cachedSummary(r.id) ?? library.notes.summary(r.id), !s.summary.isEmpty {
                    lines.append(s.summary)
                }
                let segs = library.transcript(r.id)
                let shown = library.readingLines(r.id)
                if !segs.isEmpty {
                    let body = shown.filter { !$0.isEmpty }.joined(separator: " ")
                    if !body.isEmpty {
                        lines.append("")
                        lines.append(body)
                    }
                }
                lines.append("")
            }
        }

        if !digest.dictation.isEmpty {
            lines.append("## Voice Typing (\(digest.dictation.count))")
            for e in digest.dictation {
                lines.append("- [\(e.date.formatted(date: .omitted, time: .shortened))] \(e.text)")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    static func exportWeek(days: [Date], boundary: DayBoundary, library: LibraryStore, log: DictationLog) -> String {
        var lines: [String] = []
        if let first = days.first, let last = days.last {
            lines.append("# OpenBean Weekly Review (\(first.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted)))")
        } else {
            lines.append("# OpenBean Weekly Review")
        }
        lines.append("")

        var totalSeconds: TimeInterval = 0
        var totalRecordings = 0
        var openTodos: [String] = []
        var highlights: [String] = []

        for d in days {
            let digest = DayDigest(day: d, boundary: boundary, library: library, log: log)
            totalRecordings += digest.recordings.count
            totalSeconds += digest.recordings.reduce(0) { $0 + $1.duration }

            if let overview = library.notes.diary.day(d)?.diary?.overview, !overview.isEmpty {
                highlights.append("### \(d.formatted(.dateTime.month().day().weekday(.abbreviated)))\n\(overview)")
            }

            for it in TodayTodos.items(digest, library: library) where !library.notes.isDone(it.recording.id, it.text) {
                openTodos.append("- [ ] \(it.text) (\(it.source))")
            }
        }

        let units: Set<Duration.UnitsFormatStyle.Unit> = totalSeconds >= 3600 ? [.hours, .minutes] : [.minutes]
        lines.append("- Recordings: \(totalRecordings)")
        lines.append("- Captured time: \(Duration.seconds(totalSeconds).formatted(.units(allowed: units, width: .wide)))")
        lines.append("- Open to-dos: \(openTodos.count)")
        lines.append("")

        if !openTodos.isEmpty {
            lines.append("## Open To-Dos")
            lines += openTodos
            lines.append("")
        }

        if !highlights.isEmpty {
            lines.append("## Daily Summaries")
            lines.append("")
            lines.append(highlights.joined(separator: "\n\n"))
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }
}
