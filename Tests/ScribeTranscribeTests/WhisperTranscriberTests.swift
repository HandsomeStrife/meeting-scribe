import XCTest
import Foundation
import AVFoundation
@testable import ScribeTranscribe
import ScribeCore
import ScribeAudio

final class WhisperTranscriberTests: XCTestCase {
    private func testModelPath() throws -> URL {
        if let p = ProcessInfo.processInfo.environment["SCRIBE_TEST_MODEL"] {
            return URL(fileURLWithPath: p)
        }
        let url = ModelLocator.path(forModelNamed: "ggml-base.en.bin")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path),
                          "test model missing; run: Scripts/fetch-whisper-model.sh base.en")
        return url
    }

    private func fixture(_ name: String) -> URL {
        Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: "wav")!
    }

    func test_transcribe_jfk_producesExpectedWordsAndMonotonicTimestamps() throws {
        let model = try testModelPath()
        let segs = try WhisperTranscriber(modelPath: model).transcribe(wav: fixture("jfk"))
        XCTAssertFalse(segs.isEmpty)
        let joined = segs.map(\.text).joined(separator: " ").lowercased()
        XCTAssertTrue(joined.contains("country"), "unexpected transcript: \(joined)")
        XCTAssertTrue(zip(segs, segs.dropFirst()).allSatisfy { $0.end <= $1.start + 0.001 },
                      "timestamps not monotonic")
    }

    func test_transcribe_nearSilence_returnsFewOrNoSegmentsWithoutCrashing() throws {
        let model = try testModelPath()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeSilentWav(seconds: 0.3, to: url)
        XCTAssertNoThrow(try WhisperTranscriber(modelPath: model).transcribe(wav: url))
    }

    func test_transcribe_emptyAudio_returnsEmpty() throws {
        let model = try testModelPath()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try WavWriter.write([], to: url)
        XCTAssertEqual(try WhisperTranscriber(modelPath: model).transcribe(wav: url).count, 0)
    }

    private func writeSilentWav(seconds: Double, to url: URL) throws {
        let frameCount = Int(seconds * 16000)
        try WavWriter.write([Int16](repeating: 0, count: frameCount), to: url)
    }
}
