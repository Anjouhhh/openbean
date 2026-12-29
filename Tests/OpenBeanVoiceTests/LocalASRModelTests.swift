// SPDX-License-Identifier: Apache-2.0

import Foundation
import XCTest
@testable import OpenBeanVoice

final class LocalASRModelTests: XCTestCase {
    func testModelSpecsHaveValidURLsAndSizes() {
        XCTAssertEqual(LocalASRModel.allCases.count, 3)
        for model in LocalASRModel.allCases {
            XCTAssertFalse(model.files.isEmpty)
            XCTAssertGreaterThan(model.totalBytes, 0)
            XCTAssertFalse(model.displayName.isEmpty)
            XCTAssertFalse(model.subtitle.isEmpty)
            for file in model.files {
                XCTAssertTrue(file.url.hasPrefix("https://huggingface.co/"), "\(file.url)")
                XCTAssertFalse(file.path.hasPrefix("/"))
                XCTAssertGreaterThan(file.bytes, 0)
            }
        }
    }

    func testIsInstalledRequiresVADAndAllModelFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openbean-asr-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        for model in LocalASRModel.allCases {
            XCTAssertFalse(model.isInstalled(in: dir))
        }

        // Write model files without VAD -> still false
        for file in LocalASRModel.fireRedASR2.files {
            let dest = dir.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("ok".utf8).write(to: dest)
        }
        XCTAssertFalse(LocalASRModel.fireRedASR2.isInstalled(in: dir))

        // Add VAD -> installed
        let vad = dir.appendingPathComponent("vad/silero_vad.onnx")
        try FileManager.default.createDirectory(at: vad.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("vad".utf8).write(to: vad)
        XCTAssertTrue(LocalASRModel.fireRedASR2.isInstalled(in: dir))
        XCTAssertFalse(LocalASRModel.whisperTurbo.isInstalled(in: dir))
    }

    func testSentenceRecognizerValidatesMissingFilesPerModel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openbean-asr-missing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        for model in [LocalASRModel.fireRedASR2, LocalASRModel.whisperTurbo] {
            XCTAssertThrowsError(try SentenceRecognizer(modelsDir: dir, model: model)) { error in
                guard case VoiceError.missingModel = error else {
                    return XCTFail("Expected missingModel for \(model), got \(error)")
                }
            }
        }
    }
}
