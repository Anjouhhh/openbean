// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// 记忆和搜索里的小声波：只算要画的条，画法在 SpeechWave
@MainActor
enum MiniWaves {
    /// 一天压成二十来根细条，画在记忆的日期组右边
    static func day(_ day: Date, library: LibraryStore, count: Int = 22) -> [SpeechWave.Bar] {
        let inputs = DayContent.speechInputs(library: library, device: MobileModel.shared.device, day: day)
        let slots = DaySpeech.wave(for: inputs, on: day, boundary: library.dayBoundary).slots
        guard !slots.isEmpty else { return [] }
        return (0..<count).map { i -> SpeechWave.Bar in
            let lo = i * slots.count / count
            let hi = min(max(lo + 1, (i + 1) * slots.count / count), slots.count)
            let part = slots[lo..<hi]
            let level = part.map(\.level).max() ?? 0
            if part.contains(where: { $0.state == .recording }) { return SpeechWave.Bar(level: level, tone: .signal) }
            if part.contains(where: { $0.state == .speech }) { return SpeechWave.Bar(level: level, tone: .ink) }
            if part.contains(where: { $0.state == .onRecorder }) { return SpeechWave.Bar(level: level, tone: .quiet) }
            let ahead = part.allSatisfy { $0.state == .future }
            return SpeechWave.Bar(level: 0, tone: ahead ? .hairline : .quiet)
        }
    }

    /// 一条录音的小声波，`hits`（秒）所在的位置用强调色。没有波形文件时按转写句子盖到的位置画
    static func recording(_ r: Recording, library: LibraryStore, hits: [Double], count: Int = 40) -> [SpeechWave.Bar] {
        let levels: [Double]
        if let peaks = library.peaks(r.id), !peaks.isEmpty {
            levels = SpeechWave.downsample(peaks, to: count)
        } else {
            let spans = library.transcript(r.id).map { DaySpeech.Span(start: $0.start, end: $0.end) }
            var cover = [Double](repeating: 0, count: count)
            for span in spans {
                let first = slot(span.start, duration: r.duration, count: count)
                let last = max(first, slot(span.end, duration: r.duration, count: count))
                for i in first...last { cover[i] = 0.45 }
            }
            levels = cover
        }
        let hot = Set(hits.map { slot($0, duration: r.duration, count: levels.count) })
        return levels.indices.map { i -> SpeechWave.Bar in
            hot.contains(i)
                ? SpeechWave.Bar(level: max(levels[i], 0.7), tone: .accent)
                : SpeechWave.Bar(level: levels[i], tone: .quiet)
        }
    }

    private static func slot(_ time: Double, duration: Double, count: Int) -> Int {
        guard duration > 0, count > 0 else { return 0 }
        return min(max(Int(time / duration * Double(count)), 0), count - 1)
    }
}
