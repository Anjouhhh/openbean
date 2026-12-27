// SPDX-License-Identifier: Apache-2.0

@testable import OpenBeanLibrary
import XCTest

final class UploadPolicyTests: XCTestCase {
    func testExponentialBackoffCapsAt30Minutes() {
        XCTAssertEqual(UploadPolicy.retryDelay(attempts: 1), 30)
        XCTAssertEqual(UploadPolicy.retryDelay(attempts: 2), 60)
        XCTAssertEqual(UploadPolicy.retryDelay(attempts: 3), 120)
        XCTAssertEqual(UploadPolicy.retryDelay(attempts: 10), 1800)
    }

    func testNetworkGating() {
        XCTAssertEqual(UploadPolicy.blockReason(wifiOnly: false, online: false, onWifi: false), .offline)
        XCTAssertEqual(UploadPolicy.blockReason(wifiOnly: true, online: true, onWifi: false), .waitingForWifi)
        XCTAssertNil(UploadPolicy.blockReason(wifiOnly: true, online: true, onWifi: true))
        XCTAssertNil(UploadPolicy.blockReason(wifiOnly: false, online: true, onWifi: false))
    }

    func testRetryReadinessAndMaxAttempts() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var item = UploadQueueItem(recordingId: 42, status: .pending, enqueuedAt: t0)
        XCTAssertTrue(UploadPolicy.isReady(item, now: t0))

        item = UploadPolicy.markFailed(item, error: "timeout", now: t0)
        XCTAssertFalse(UploadPolicy.isReady(item, now: t0.addingTimeInterval(10)))
        XCTAssertTrue(UploadPolicy.isReady(item, now: t0.addingTimeInterval(35)))

        for i in 2...UploadPolicy.maxAutoAttempts {
            item = UploadPolicy.markFailed(item, error: "fail \(i)", now: t0)
        }
        XCTAssertFalse(UploadPolicy.isReady(item, now: t0.addingTimeInterval(99_999)))
    }

    func testRetentionProtectsLocalAudioWhileAwaitingUpload() {
        let now = Date()
        let old = now.addingTimeInterval(-10 * 86_400)
        let keep = AudioRetentionPolicy.check(
            source: .heart, retention: .sevenDays, audioExists: true,
            transcriptLines: 5, syncedAt: old, now: now,
            awaitingRecorderDelete: false, awaitingUpload: true
        )
        XCTAssertEqual(keep, .awaitingUpload)

        let allowed = AudioRetentionPolicy.check(
            source: .heart, retention: .sevenDays, audioExists: true,
            transcriptLines: 5, syncedAt: old, now: now,
            awaitingRecorderDelete: false, awaitingUpload: false
        )
        XCTAssertNil(allowed)
    }
}
