import XCTest
@testable import ScribePipeline
import ScribeCore
import ScribeTranscribe
import ScribeDiarize

/// Smoke test for the end-to-end processing path. Gated on the whisper and diarisation models
/// being present (same policy as SpeakerDiarizerTests), so it runs for real where they exist
/// and skips cleanly in a bare checkout.
final class MeetingProcessorTests: XCTestCase {
    private var modelsReady: Bool {
        let whisper = ModelLocator.path(forModelNamed: "ggml-large-v3-turbo.bin").path
        let whisperBase = ModelLocator.path(forModelNamed: "ggml-base.en.bin").path
        let fm = FileManager.default
        return (fm.fileExists(atPath: whisper) || fm.fileExists(atPath: whisperBase))
            && fm.fileExists(atPath: DiarizeModelLocator.segmentationModel.path)
            && fm.fileExists(atPath: DiarizeModelLocator.embeddingModel.path)
    }

    func test_process_producesFolderWithContractFiles() async throws {
        try XCTSkipUnless(modelsReady, "whisper + diarisation models not present")
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "two-speakers", withExtension: "wav"))
        let whisper = ModelLocator.path(forModelNamed: "ggml-large-v3-turbo.bin")
        let model = FileManager.default.fileExists(atPath: whisper.path)
            ? whisper : ModelLocator.path(forModelNamed: "ggml-base.en.bin")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: out) }

        let options = ProcessOptions(modelPath: model, appBundleID: "com.test.app", outDirectory: out,
                                     diarize: true, useCalendar: false, title: "Smoke Test")
        let result = try await MeetingProcessor().process(
            micURL: fixture, themURL: fixture,
            startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 16),
            options: options)

        XCTAssertFalse(result.meetingID.isEmpty)
        for name in ["transcript.md", "transcript.json", "meta.json", "status.json"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: result.folder.appendingPathComponent(name).path),
                          "missing \(name)")
        }
    }
}
