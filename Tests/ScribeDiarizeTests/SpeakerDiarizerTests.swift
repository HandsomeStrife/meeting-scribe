import XCTest
@testable import ScribeDiarize
import ScribeCore

final class SpeakerDiarizerTests: XCTestCase {

    private func fixture(_ name: String) -> URL {
        Bundle.module.url(forResource: name, withExtension: "wav")!
    }

    func test_diarize_twoSpeakerClip_findsTwoSpeakers() throws {
        let seg = DiarizeModelLocator.segmentationModel
        let emb = DiarizeModelLocator.embeddingModel
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: seg.path)
                && FileManager.default.fileExists(atPath: emb.path),
            "diarisation models missing; run Scripts/fetch-diarization-models.sh")

        let diarizer = try SpeakerDiarizer(segmentationModel: seg, embeddingModel: emb)
        let out = try diarizer.diarize(wav: fixture("two-speakers"))

        XCTAssertGreaterThanOrEqual(Set(out.map(\.speaker)).count, 2)
        // Result is sorted by start time.
        XCTAssertTrue(zip(out, out.dropFirst()).allSatisfy { $0.start <= $1.start })
    }
}
