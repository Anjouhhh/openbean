// SPDX-License-Identifier: Apache-2.0

import Foundation
import XCTest
@testable import OpenBeanVoice

final class SpeakerDiarizerTests: XCTestCase {
    private func makeVector(dim: Int, dominantIndex: Int, noise: Float = 0.05) -> [Float] {
        var v = [Float](repeating: noise, count: dim)
        v[dominantIndex] = 1.0
        return SpeakerMath.normalized(v)
    }

    private func makeWindows(dim: Int, entries: [(sentence: Int, vec: [Float])]) -> SpeakerWindows {
        var w = SpeakerWindows(dim: dim)
        for e in entries {
            w.append(sentence: e.sentence, rmsDb: -18, vector: e.vec)
        }
        return w
    }

    func testSeparatesTwoAndThreeSpeakersDeterministically() {
        let dim = 8
        let vA = makeVector(dim: dim, dominantIndex: 0)
        let vB = makeVector(dim: dim, dominantIndex: 2)
        let vC = makeVector(dim: dim, dominantIndex: 5)

        let times: [(Double, Double)] = [
            (0, 2), (2.2, 4.2), (4.4, 6.4), (6.6, 8.6), (8.8, 10.8), (11.0, 13.0)
        ]
        let w = makeWindows(dim: dim, entries: [
            (0, vB), (1, vB), (2, vC), (3, vC), (4, vA), (5, vA)
        ])

        // Without wearer: IDs start at 1 in first-seen order
        let labels = SpeakerDiarizer.cluster(windows: w, times: times)
        XCTAssertEqual(labels, [1, 1, 2, 2, 3, 3])

        // With wearer matching vA: vA maps to 0, others stay 1, 2
        let labelsWithMe = SpeakerDiarizer.cluster(windows: w, times: times, wearerVector: vA)
        XCTAssertEqual(labelsWithMe, [1, 1, 2, 2, 0, 0])
    }

    func testMergesCloseSingleSentenceOutlierIntoNearestCluster() {
        let dim = 8
        let vA = makeVector(dim: dim, dominantIndex: 0)
        let vB = makeVector(dim: dim, dominantIndex: 3)
        // Slightly noisy vector still close to vA
        var noisyA = vA
        noisyA[1] = 0.65
        noisyA = SpeakerMath.normalized(noisyA)

        let times: [(Double, Double)] = [(0, 2), (2.1, 4.1), (4.2, 6.2), (6.3, 8.3), (8.4, 10.4)]
        let w = makeWindows(dim: dim, entries: [
            (0, vA), (1, vA), (2, vB), (3, vB), (4, noisyA)
        ])
        let labels = SpeakerDiarizer.cluster(windows: w, times: times, wearerVector: vA)
        XCTAssertEqual(labels[0], 0)
        XCTAssertEqual(labels[1], 0)
        XCTAssertEqual(labels[2], 1)
        XCTAssertEqual(labels[3], 1)
        XCTAssertEqual(labels[4], 0)
    }

    func testShortSentenceInheritsNeighbourSpeaker() {
        let dim = 8
        let vA = makeVector(dim: dim, dominantIndex: 0)
        let vB = makeVector(dim: dim, dominantIndex: 4)
        let times: [(Double, Double)] = [
            (0.0, 2.0), // A
            (2.2, 2.6), // short sentence (< 0.8s)
            (2.8, 4.8), // A
            (5.0, 7.0), // B
            (7.3, 7.7), // short trailing sentence close to B
        ]
        let w = makeWindows(dim: dim, entries: [
            (0, vA), (2, vA), (3, vB)
        ])
        let labels = SpeakerDiarizer.cluster(windows: w, times: times)
        XCTAssertEqual(labels, [1, 1, 1, 2, 2])
    }

    func testTranscriptSegmentSpeakerCodableBackwardsCompatible() throws {
        let legacyJSON = #"{"start":1.0,"end":2.5,"text":"hello"}"#
        let decoded = try JSONDecoder().decode(TranscriptSegment.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.speaker)

        var seg = TranscriptSegment(start: 1.0, end: 2.5, text: "hello", speaker: 2)
        let encoded = try JSONEncoder().encode(seg)
        let roundTrip = try JSONDecoder().decode(TranscriptSegment.self, from: encoded)
        XCTAssertEqual(roundTrip.speaker, 2)
        seg.clearSpeaker()
        XCTAssertNil(seg.speaker)
    }
}
