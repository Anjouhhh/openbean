// SPDX-License-Identifier: Apache-2.0

import CryptoKit
@testable import OpenBeanKit
import XCTest

final class RecorderBindingTests: XCTestCase {
    private let account = String(repeating: "ab", count: 20)

    func testAuthPayloadLayoutAndRoundTrip() throws {
        let c = BindingCredentials(accountId: account, key: (0..<32).map { UInt8($0) })
        let nonce = (0..<16).map { UInt8(0xA0 + $0) }
        let p = try RecorderBinding.authPayload(c, timestamp: 0x6B13_30C7, nonce: nonce)
        XCTAssertEqual(p.count, 62)
        XCTAssertEqual(p[0], 0x2C)
        XCTAssertEqual(p[45], 0x10)
        XCTAssertEqual(Array(p[46...]), nonce)
        let plain = try AESCTR.apply(key: c.key, iv: nonce, data: Array(p[1..<45]))
        XCTAssertEqual(Array(plain[..<40]), Array(account.utf8))
        XCTAssertEqual(Array(plain[40...]), [0xC7, 0x30, 0x13, 0x6B])
    }

    func testBindPayloadAndConfirm() throws {
        let host = P256.KeyAgreement.PrivateKey(), device = P256.KeyAgreement.PrivateKey()
        let pub = Array(host.publicKey.x963Representation)
        let p = RecorderBinding.bindPayload(accountId: account, timestamp: 1, publicKey: pub)
        XCTAssertEqual(p.count, 112)
        XCTAssertEqual(Array(p[..<2]), [0x01, 40])
        XCTAssertEqual(Array(p[42..<47]), [1, 0, 0, 0, 0x41])
        XCTAssertEqual(Array(p[47...]), pub)

        let shared = try device.sharedSecretFromKeyAgreement(with: host.publicKey).withUnsafeBytes { Array($0) }
        let confirm: [UInt8] = [0x01, 0x41] + Array(device.publicKey.x963Representation) + [0x20] + shared
        let c = try XCTUnwrap(RecorderBinding.parseBindConfirm(confirm))
        XCTAssertEqual(c.shared, shared)
        let mine = try host.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: c.devicePublicKey))
            .withUnsafeBytes { Array($0) }
        XCTAssertEqual(mine, shared)
        XCTAssertEqual(RecorderBinding.deriveKey(shared: shared).count, 32)
    }

    func testCredentialsSaveLoadAndProtection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ob-bind-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("d3200-auth.json")
        let c = BindingCredentials(accountId: account, key: (0..<32).map { UInt8($0) })

        try c.save(to: url)
        XCTAssertEqual(BindingCredentials.load(from: url), c)
        XCTAssertTrue(BindingCredentials.exists(at: url))

        // Refuses overwrite by default
        XCTAssertThrowsError(try c.save(to: url)) { err in
            XCTAssertEqual(err as? RecorderBindingError, .alreadyExists(url.path))
        }

        // Explicit overwrite works
        let c2 = BindingCredentials(accountId: String(repeating: "cd", count: 20), key: (0..<32).map { UInt8(31 - $0) })
        try c2.save(to: url, overwrite: true)
        XCTAssertEqual(BindingCredentials.load(from: url), c2)

        // JSON export/import round-trip
        let json = try c2.encodedJSON(pretty: true)
        XCTAssertEqual(BindingCredentials.parseJSON(json), c2)
        XCTAssertNil(BindingCredentials.parseJSON("{\"accountId\":\"abc\",\"bindingKeyHex\":\"short\"}"))

        // Remove cleans up
        try BindingCredentials.remove(at: url)
        XCTAssertFalse(BindingCredentials.exists(at: url))
    }

    func testListRefusalDetection() {
        XCTAssertEqual(RecorderBinding.listRefusalError(payload: [0xFF]), .unauthorized)
        XCTAssertEqual(RecorderBinding.listRefusalError(payload: [0xFE]), .unbound)
        XCTAssertNil(RecorderBinding.listRefusalError(payload: []))
        XCTAssertNil(RecorderBinding.listRefusalError(payload: [0x00, 0x00]))
    }

    func testList1AFormatParsing() {
        // count=2, each 8 bytes: fileId u32 LE + durationMs u32 LE
        var payload: [UInt8] = [0x02, 0x00]
        payload += [0x10, 0x20, 0x30, 0x6A, 0xE8, 0x03, 0x00, 0x00] // duration 1000 ms
        payload += [0x20, 0x20, 0x30, 0x6A, 0xD0, 0x07, 0x00, 0x00] // duration 2000 ms
        let page = FileListPage(payload: payload, withEndTime: false)
        XCTAssertEqual(page.declaredCount, 2)
        XCTAssertEqual(page.files.count, 2)
        XCTAssertNil(page.files[0].endTime)
        XCTAssertEqual(page.files[0].durationMs, 1000)
        XCTAssertEqual(page.files[1].durationMs, 2000)
    }
}
