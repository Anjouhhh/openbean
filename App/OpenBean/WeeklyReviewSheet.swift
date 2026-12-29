// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Calm 7-day summary sheet accessible from the "This Week" pill in Today or via ⌘K.
struct WeeklyReviewSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var library: LibraryStore { model.library }
    private var boundary: DayBoundary { DayBoundary(startHour: model.settings.dayStartHour) }
    private var today: Date { boundary.day(of: Date()) }
    private var days: [Date] {
        let offsetFromMonday = (boundary.calendar.component(.weekday, from: today) + 5) % 7
        let monday = boundary.day(today, offsetBy: -offsetFromMonday)
        return (0..<7).map { boundary.day(monday, offsetBy: $0) }
    }

    var body: some View {
        let digests = days.map { DayDigest(day: $0, boundary: boundary, library: library, log: model.log) }
        let totalRecordings = digests.reduce(0) { $0 + $1.recordings.count }
        let totalSeconds = digests.reduce(0.0) { $0 + $1.recordings.reduce(0) { $0 + $1.duration } }
        let totalMarks = digests.reduce(0) { $0 + $1.recordings.reduce(0) { $0 + library.marks($1.id).count } }
        // Legacy built-in voice typing stat tile disabled.
        // let totalDictations = digests.reduce(0) { $0 + $1.dictation.count }
        let allOpenTodos = digests.flatMap { d in
            TodayTodos.items(d, library: library).filter { !library.notes.isDone($0.recording.id, $0.text) }
        }
        let diaryDays = days.reversed().compactMap { d -> (Date, String)? in
            guard let overview = library.notes.diary.day(d)?.diary?.overview, !overview.isEmpty else { return nil }
            return (d, overview)
        }

        VStack(spacing: 0) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This Week")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(MacBeanTheme.ink)
                    if let first = days.first, let last = days.last {
                        Text("\(first.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted))")
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                }
                Spacer()
                Button {
                    let md = ContextExporter.exportWeek(days: days, boundary: boundary, library: library, log: model.log)
                    ContextExporter.copy(md)
                    withAnimation { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.8))
                        withAnimation { copied = false }
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy Week for AI", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .tint(copied ? MacBeanTheme.sage : MacBeanTheme.accent)
                .controlSize(.small)
                .macPointerCursor()

                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .macPointerCursor()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(MacBeanTheme.surface)

            MacHairline()

            MacQuietScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Stats row
                    HStack(spacing: 12) {
                        statTile(title: "Captured", value: formatDuration(totalSeconds), icon: "waveform", tint: MacBeanTheme.accent)
                        statTile(title: "Recordings", value: "\(totalRecordings)", icon: "circle.grid.2x2", tint: MacBeanTheme.slate)
                        statTile(title: "Marked", value: "\(totalMarks)", icon: "flag.fill", tint: MacBeanTheme.ochre)
                        // statTile(title: "Voice typing", value: "\(totalDictations)", icon: "mic.fill", tint: MacBeanTheme.sage)
                    }

                    // Open To-Dos
                    if !allOpenTodos.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            MacSectionKicker(title: "Open to-dos", trailing: "\(allOpenTodos.count)")
                                .padding(.horizontal, 4)
                            MacPaperCard(padding: 0) {
                                VStack(spacing: 0) {
                                    ForEach(Array(allOpenTodos.enumerated()), id: \.offset) { idx, it in
                                        let r = it.recording, t = it.text
                                        TodoRow(
                                            text: t,
                                            done: Binding(
                                                get: { library.notes.isDone(r.id, t) },
                                                set: { library.notes.setDone(r.id, t, $0) }
                                            ),
                                            source: it.source
                                        )
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
                                        if idx < allOpenTodos.count - 1 {
                                            MacHairline(leading: 42)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Daily Summaries
                    VStack(alignment: .leading, spacing: 8) {
                        MacSectionKicker(title: "Daily summaries")
                            .padding(.horizontal, 4)
                        if diaryDays.isEmpty {
                            MacPaperCard(padding: 18) {
                                Text("Daily summaries appear here automatically once your recordings are transcribed and an AI service is configured.")
                                    .font(.callout)
                                    .foregroundStyle(MacBeanTheme.inkSecondary)
                            }
                        } else {
                            MacPaperCard(padding: 0) {
                                VStack(spacing: 0) {
                                    ForEach(Array(diaryDays.enumerated()), id: \.element.0) { idx, pair in
                                        let (day, overview) = pair
                                        Button {
                                            model.nav.day = day >= today ? nil : day
                                            dismiss()
                                        } label: {
                                            HStack(alignment: .top, spacing: 14) {
                                                Text(day.formatted(.dateTime.month().day().weekday(.abbreviated)))
                                                    .font(.callout.weight(.semibold).monospacedDigit())
                                                    .foregroundStyle(MacBeanTheme.accent)
                                                    .frame(width: 92, alignment: .leading)
                                                Text(overview)
                                                    .font(.callout)
                                                    .foregroundStyle(MacBeanTheme.ink)
                                                    .lineLimit(3)
                                                    .multilineTextAlignment(.leading)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                Image(systemName: "chevron.right")
                                                    .font(.caption2)
                                                    .foregroundStyle(MacBeanTheme.inkTertiary)
                                                    .padding(.top, 4)
                                            }
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 12)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .macPointerCursor()
                                        if idx < diaryDays.count - 1 {
                                            MacHairline(leading: 16)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
        }
        .frame(width: 680, height: 560)
        .background(MacBeanTheme.canvas)
    }

    private func statTile(title: LocalizedStringKey, value: String, icon: String, tint: Color) -> some View {
        MacPaperCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(verbatim: value)
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(MacBeanTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
            }
        }
    }

    private func formatDuration(_ secs: TimeInterval) -> String {
        if secs < 60 { return String(localized: "0 min") }
        let units: Set<Duration.UnitsFormatStyle.Unit> = secs >= 3600 ? [.hours, .minutes] : [.minutes]
        return Duration.seconds(secs).formatted(.units(allowed: units, width: .abbreviated))
    }
}
