// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OpenBeanKit

final class VirtualMicRingBufferTests: XCTestCase {
    private final class FakeClock: @unchecked Sendable {
        var nowNs: UInt64 = 1_000_000_000
        func advance(ms: UInt64) { nowNs += ms * 1_000_000 }
    }

    private func pushConstant(_ ring: VirtualMicRingBuffer, value: Float, count: Int, gain: Float = 1.0, sequence: UInt32? = nil) {
        let samples = [Float](repeating: value, count: count)
        _ = samples.withUnsafeBufferPointer {
            ring.push($0, gain: gain, sequence: sequence)
        }
    }

    private func pop(_ ring: VirtualMicRingBuffer, count: Int) -> [Float] {
        var out = [Float](repeating: -999, count: count)
        out.withUnsafeMutableBufferPointer {
            ring.pop(into: $0.baseAddress!, frameCount: count)
        }
        return out
    }

    func testPrimeGatingAndFadeIn() {
        let clock = FakeClock()
        let ring = VirtualMicRingBuffer(primeMs: 20, clock: { clock.nowNs }) // 960 samples

        // Below prime threshold -> outputs silence
        pushConstant(ring, value: 0.5, count: 480)
        let silent = pop(ring, count: 240)
        XCTAssertTrue(silent.allSatisfy { $0 == 0 })
        XCTAssertEqual(ring.snapshot().totals.pulled, 0)

        // Crossing prime threshold -> starts playing with 5 ms fade-in
        pushConstant(ring, value: 0.5, count: 480)
        let first = pop(ring, count: 300)
        XCTAssertGreaterThan(first[0], 0)
        XCTAssertLessThan(first[0], 0.05) // faded in from 0
        XCTAssertEqual(first[250], 0.5, accuracy: 1e-5) // steady state after 240 samples
        XCTAssertEqual(ring.snapshot().totals.pulled, 300)
    }

    func testUnderrunFadeOutAndAdaptivePrimeGrowth() {
        let clock = FakeClock()
        let ring = VirtualMicRingBuffer(primeMs: 10, primeStepMs: 10, primeMaxMs: 30, clock: { clock.nowNs })

        // Fill 960 samples (20 ms) so there is a steady-state plateau between 5 ms fade-in and 5 ms fade-out
        pushConstant(ring, value: 0.6, count: 960)
        // Request 1200 -> triggers underrun after 960 with fade-out at end
        let out = pop(ring, count: 1200)
        XCTAssertEqual(out[400], 0.6, accuracy: 1e-5)
        XCTAssertLessThan(out[959], 0.05) // faded out cleanly before silence
        XCTAssertEqual(out[960], 0)
        XCTAssertEqual(out[1199], 0)

        let snap = ring.snapshot()
        XCTAssertEqual(snap.totals.underruns, 1)
        XCTAssertEqual(snap.primeTarget, 20 * VirtualMicRingBuffer.samplesPerMs) // grew from 10 ms to 20 ms
    }

    func testSoftClipContinuityAndBounds() {
        XCTAssertEqual(VirtualMicRingBuffer.softClip(0.0), 0.0)
        XCTAssertEqual(VirtualMicRingBuffer.softClip(0.8), 0.8, accuracy: 1e-6)
        XCTAssertEqual(VirtualMicRingBuffer.softClip(-0.5), -0.5, accuracy: 1e-6)
        XCTAssertGreaterThan(VirtualMicRingBuffer.softClip(0.85), 0.8)
        XCTAssertLessThanOrEqual(VirtualMicRingBuffer.softClip(5.0), 1.0)
        XCTAssertGreaterThanOrEqual(VirtualMicRingBuffer.softClip(-5.0), -1.0)
        XCTAssertEqual(VirtualMicRingBuffer.softClip(.nan), 0.0)
        XCTAssertEqual(VirtualMicRingBuffer.softClip(.infinity), 0.0)
    }

    func testQuietFrameCatchUpOnSustainedBacklog() {
        let clock = FakeClock()
        let ring = VirtualMicRingBuffer(
            capacityMs: 2_000,
            primeMs: 10,
            catchUpWindowMs: 100,
            catchUpHoldoffMs: 0,
            excessMs: 40,
            cushionMs: 20,
            forceDropMs: 5_000,
            clock: { clock.nowNs }
        )

        // Start playback with loud frames so rmsAverage tracks ~0.5
        pushConstant(ring, value: 0.5, count: 960 * 3) // 60 ms
        _ = pop(ring, count: 480) // start playing, remaining = 50 ms (> 40 ms excess)

        clock.advance(ms: 150)
        // Push loud frame -> closes window and schedules pendingDrop (~30 ms)
        pushConstant(ring, value: 0.5, count: 960)
        // Push quiet frames -> should be dropped to catch up
        pushConstant(ring, value: 0.001, count: 960)
        pushConstant(ring, value: 0.001, count: 960)
        // Next loud frame splices in with crossfade
        pushConstant(ring, value: 0.5, count: 960)

        let snap = ring.snapshot()
        XCTAssertGreaterThan(snap.totals.dropped, 0)
    }

    func testDrainFlushesSubPrimeTail() {
        let clock = FakeClock()
        let ring = VirtualMicRingBuffer(primeMs: 200, clock: { clock.nowNs })

        // Push only 10 ms (far below 200 ms prime threshold)
        pushConstant(ring, value: 0.4, count: 480)
        ring.drain()

        let out = pop(ring, count: 480)
        XCTAssertGreaterThan(out[250], 0.35)
        XCTAssertEqual(ring.snapshot().totals.pulled, 480)
        XCTAssertEqual(ring.snapshot().totals.underruns, 0)
        XCTAssertEqual(ring.bufferedMs, 0, accuracy: 0.01)
    }
}
