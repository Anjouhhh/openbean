// SPDX-License-Identifier: Apache-2.0
//
// Adaptive BLE jitter ring buffer with quiet-frame catch-up, fade-in/fade-out,
// and soft-knee tanh limiting. Design adapted from forrestchang/beanmic (Apache-2.0).

import Foundation
import os.lock

/// Real-time audio jitter buffer (48 kHz mono Float32, zero allocations in `pop`).
///
/// The recorder's BLE live stream arrives in bursts (~290 ms apart). Rather than hard-truncating
/// bursts or zero-inserting clicks on brief gaps, this buffer:
/// - holds up to 2 s of audio without instant trimming;
/// - primes to an adaptive pre-buffer target (starting at 200 ms, +100 ms per underrun up to 800 ms);
/// - applies 5 ms linear fade-in/fade-out across underruns and recovery;
/// - catches up sustained backlog (6 s minimum level > 350 ms, with 30 s post-underrun holdoff)
///   by skipping whole quiet frames and crossfading at the splice;
/// - applies a smooth `tanh` soft-knee limiter above 0.8 instead of hard clipping.
public final class VirtualMicRingBuffer: @unchecked Sendable {
    public struct Totals: Equatable, Sendable {
        public var frames = 0
        public var pulled = 0
        public var silence = 0
        public var underruns = 0
        public var dropped = 0
        public var overflow = 0
        public var wouldClip = 0
        public var seqGaps = 0

        public init() {}
    }

    public struct Extremes: Equatable, Sendable {
        public var minLevel = Int.max
        public var maxLevel = 0
        public var maxArrivalGapNs: UInt64 = 0

        public init() {}
    }

    public struct Snapshot: Sendable {
        public var totals: Totals
        public var window: Extremes
        public var session: Extremes
        public var buffered: Int
        public var primeTarget: Int

        public func summary(since previous: Totals = .init(), extremes: Extremes) -> String {
            let ms = Double(VirtualMicRingBuffer.samplesPerMs)
            let minText = extremes.minLevel == Int.max ? "—" : String(format: "%.0fms", Double(extremes.minLevel) / ms)
            return String(
                format: "frames=%ld gaps=%ld buf=%.0fms min=%@ max=%.0fms underruns=%ld silence=%.0fms dropped=%.0fms overflow=%.0fms maxGap=%.0fms wouldClip=%ld prime=%.0fms",
                totals.frames - previous.frames,
                totals.seqGaps - previous.seqGaps,
                Double(buffered) / ms,
                minText,
                Double(extremes.maxLevel) / ms,
                totals.underruns - previous.underruns,
                Double(totals.silence - previous.silence) / ms,
                Double(totals.dropped - previous.dropped) / ms,
                Double(totals.overflow - previous.overflow) / ms,
                Double(extremes.maxArrivalGapNs) / 1_000_000,
                totals.wouldClip - previous.wouldClip,
                Double(primeTarget) / ms
            )
        }
    }

    public static let samplesPerMs = 48
    public static let fadeLength = 240  // 5 ms @ 48 kHz
    public static let knee: Float = 0.8

    private var lock = os_unfair_lock()
    private let clock: () -> UInt64
    private let capacity: Int
    private var storage: [Float]
    private var readIndex = 0
    private var writeIndex = 0
    private var count = 0

    // Playback state
    private var playing = false
    private var draining = false
    private var fadeInDone = Int.max
    private let primeInitial: Int
    private let primeStep: Int
    private let primeMax: Int
    private var primeTarget: Int

    // Backlog catch-up
    private let windowNs: UInt64
    private let holdoffNs: UInt64
    private let forceDropNs: UInt64
    private let excessThreshold: Int
    private let cushion: Int
    private var windowStart: UInt64 = 0
    private var windowMin = Int.max
    private var lastUnderrunNs: UInt64 = 0
    private var pendingDrop = 0
    private var pendingSince: UInt64 = 0
    private var joinFade = false
    private var rmsAverage: Float = -1

    // Live metering
    private var latestPeak: Float = 0
    private var latestRms: Float = 0

    // Telemetry
    private var totals = Totals()
    private var windowExtremes = Extremes()
    private var sessionExtremes = Extremes()
    private var lastPushNs: UInt64 = 0
    private var lastSequence: UInt32?

    public init(capacityMs: Int = 2_000,
                primeMs: Int = 200, primeStepMs: Int = 100, primeMaxMs: Int = 800,
                catchUpWindowMs: Int = 6_000, catchUpHoldoffMs: Int = 30_000,
                excessMs: Int = 350, cushionMs: Int = 120, forceDropMs: Int = 2_000,
                clock: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        let ms = Self.samplesPerMs
        capacity = max(1, capacityMs) * ms
        storage = [Float](repeating: 0, count: capacity)
        primeInitial = max(0, primeMs) * ms
        primeStep = max(0, primeStepMs) * ms
        primeMax = max(primeInitial, primeMaxMs * ms)
        primeTarget = primeInitial
        windowNs = UInt64(max(0, catchUpWindowMs)) * 1_000_000
        holdoffNs = UInt64(max(0, catchUpHoldoffMs)) * 1_000_000
        forceDropNs = UInt64(max(0, forceDropMs)) * 1_000_000
        excessThreshold = max(0, excessMs) * ms
        cushion = max(0, cushionMs) * ms
        self.clock = clock
    }

    public func clear() {
        os_unfair_lock_lock(&lock)
        readIndex = 0
        writeIndex = 0
        count = 0
        playing = false
        draining = false
        fadeInDone = Int.max
        primeTarget = primeInitial
        windowStart = 0
        windowMin = Int.max
        lastUnderrunNs = 0
        pendingDrop = 0
        pendingSince = 0
        joinFade = false
        rmsAverage = -1
        latestPeak = 0
        latestRms = 0
        totals = Totals()
        windowExtremes = Extremes()
        sessionExtremes = Extremes()
        lastPushNs = 0
        lastSequence = nil
        os_unfair_lock_unlock(&lock)
    }

    /// Marks the session as finishing so any buffered tail plays out without waiting for `primeTarget`.
    public func drain() {
        os_unfair_lock_lock(&lock)
        draining = true
        os_unfair_lock_unlock(&lock)
    }

    public var bufferedMs: Double {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return Double(count) / Double(Self.samplesPerMs)
    }

    public var peakLevel: Float {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return latestPeak
    }

    public var rmsLevel: Float {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return latestRms
    }

    public func snapshot(resetWindow: Bool = false) -> Snapshot {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        let snap = Snapshot(
            totals: totals,
            window: windowExtremes,
            session: sessionExtremes,
            buffered: count,
            primeTarget: primeTarget
        )
        if resetWindow { windowExtremes = Extremes() }
        return snap
    }

    /// Passes values in `[-0.8, 0.8]` through unchanged; smoothly compresses above 0.8 via `tanh`.
    @inline(__always)
    public static func softClip(_ x: Float) -> Float {
        guard x.isFinite else { return 0 }
        let a = abs(x)
        guard a > knee else { return x }
        let y = knee + (1 - knee) * tanh((a - knee) / (1 - knee))
        return x < 0 ? -y : y
    }

    @inline(__always)
    private static func shape(_ raw: Float, gain: Float) -> Float {
        softClip(raw.isFinite ? raw * gain : 0)
    }

    /// Pushes one decoded 48 kHz mono frame. Returns the pre-gain peak amplitude.
    @discardableResult
    public func push(_ samples: UnsafeBufferPointer<Float>, gain: Float = 2.0, sequence: UInt32? = nil) -> Float {
        let n = samples.count
        guard n > 0 else { return 0 }
        var rawPeak: Float = 0
        var sumSquares: Float = 0
        for s in samples where s.isFinite {
            let a = abs(s)
            if a > rawPeak { rawPeak = a }
            sumSquares += s * s
        }
        let rms = (sumSquares / Float(n)).squareRoot()
        let now = clock()

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        latestPeak = min(1.0, rawPeak * max(gain, 0))
        latestRms = min(1.0, rms * max(gain, 0))
        totals.frames += 1
        if lastPushNs != 0, now > lastPushNs {
            let gap = now - lastPushNs
            if gap > windowExtremes.maxArrivalGapNs { windowExtremes.maxArrivalGapNs = gap }
            if gap > sessionExtremes.maxArrivalGapNs { sessionExtremes.maxArrivalGapNs = gap }
        }
        lastPushNs = now
        if let sequence {
            if let last = lastSequence, sequence > last {
                totals.seqGaps += Int(sequence - last - 1)
            }
            lastSequence = sequence
        }

        evaluateCatchUp(now: now)
        rmsAverage = rmsAverage < 0 ? rms : rmsAverage + 0.02 * (rms - rmsAverage)

        if pendingDrop > 0 {
            if pendingDrop < n + Self.fadeLength || count < cushion + n + Self.fadeLength {
                pendingDrop = 0
            } else if rms <= rmsAverage * 0.6 || (now >= pendingSince && now &- pendingSince >= forceDropNs) {
                pendingDrop -= n + Self.fadeLength
                totals.dropped += n
                joinFade = true
                return rawPeak
            }
        }

        var start = 0
        if joinFade {
            joinFade = false
            let f = min(Self.fadeLength, n, count)
            for k in 0..<f {
                var idx = writeIndex - f + k
                if idx < 0 { idx += capacity }
                let w = Float(k + 1) / Float(f + 1)
                storage[idx] = storage[idx] * (1 - w) + Self.shape(samples[k], gain: gain) * w
            }
            start = f
            totals.dropped += f
        }

        for i in start..<n {
            let boosted = samples[i].isFinite ? samples[i] * gain : 0
            if abs(boosted) > 1 { totals.wouldClip += 1 }
            if count == capacity {
                readIndex += 1
                if readIndex == capacity { readIndex = 0 }
                count -= 1
                totals.overflow += 1
            }
            storage[writeIndex] = Self.softClip(boosted)
            writeIndex += 1
            if writeIndex == capacity { writeIndex = 0 }
            count += 1
        }
        if count > windowExtremes.maxLevel { windowExtremes.maxLevel = count }
        if count > sessionExtremes.maxLevel { sessionExtremes.maxLevel = count }
        return rawPeak
    }

    private func evaluateCatchUp(now: UInt64) {
        if windowStart == 0 {
            windowStart = now
            return
        }
        guard now >= windowStart, now - windowStart >= windowNs else { return }
        let recentUnderrun = lastUnderrunNs != 0 && now >= lastUnderrunNs && now &- lastUnderrunNs < holdoffNs
        if playing, !recentUnderrun, windowMin != Int.max, windowMin > excessThreshold, pendingDrop == 0 {
            pendingDrop = windowMin - cushion
            pendingSince = now
        }
        windowMin = Int.max
        windowStart = now
    }

    /// Pops `frameCount` mono Float32 samples into `out` (hard real-time safe: zero allocations).
    public func pop(into out: UnsafeMutablePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        let now = clock()
        var produced = 0

        os_unfair_lock_lock(&lock)
        if !playing, count > 0, count >= primeTarget || draining {
            playing = true
            fadeInDone = 0
        }
        if playing {
            let available = min(frameCount, count)
            let underrun = available < frameCount
            let fadeOutLength = underrun ? min(available, Self.fadeLength) : 0
            let fadeOutStart = available - fadeOutLength
            for i in 0..<available {
                var s = storage[readIndex]
                readIndex += 1
                if readIndex == capacity { readIndex = 0 }
                if fadeInDone < Self.fadeLength {
                    fadeInDone += 1
                    s *= Float(fadeInDone) / Float(Self.fadeLength + 1)
                }
                if i >= fadeOutStart {
                    s *= Float(available - i) / Float(fadeOutLength + 1)
                }
                out[i] = s
            }
            count -= available
            produced = available
            totals.pulled += available
            if underrun {
                playing = false
                if !draining {
                    totals.underruns += 1
                    primeTarget = min(primeTarget + primeStep, primeMax)
                    lastUnderrunNs = now
                }
                windowMin = Int.max
                windowStart = now
                latestPeak = 0
                latestRms = 0
            } else {
                if count < windowMin { windowMin = count }
                if count < windowExtremes.minLevel { windowExtremes.minLevel = count }
                if count < sessionExtremes.minLevel { sessionExtremes.minLevel = count }
            }
        }
        if produced < frameCount, !draining, lastPushNs != 0, now >= lastPushNs, now - lastPushNs < 1_000_000_000 {
            totals.silence += frameCount - produced
        }
        os_unfair_lock_unlock(&lock)

        if produced < frameCount {
            for i in produced..<frameCount { out[i] = 0 }
        }
    }
}
