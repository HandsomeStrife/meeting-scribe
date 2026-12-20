import XCTest
@testable import ScribeCore

final class DiarizationTests: XCTestCase {

    private func them(_ start: Double, _ end: Double) -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, speaker: .them, text: "x", confidence: nil)
    }

    func test_applyDiarization_labelsByMaxOverlapInFirstAppearanceOrder() {
        let them = [them(0, 2), them(2, 4), them(4, 6)]
        let diar = [DiarizationSegment(speaker: 5, start: 0, end: 2),   // cluster 5 first -> them-1
                    DiarizationSegment(speaker: 2, start: 2, end: 4),   // cluster 2 next  -> them-2
                    DiarizationSegment(speaker: 5, start: 4, end: 6)]   // cluster 5 again -> them-1
        let out = applyDiarization(to: them, diarization: diar)
        XCTAssertEqual(out.map(\.speaker), [.themSpeaker(1), .themSpeaker(2), .themSpeaker(1)])
        XCTAssertEqual(distinctThemSpeakerCount(out), 2)
    }

    func test_applyDiarization_segmentWithNoOverlapStaysThem() {
        let out = applyDiarization(to: [them(10, 11)],
                                   diarization: [DiarizationSegment(speaker: 0, start: 0, end: 1)])
        XCTAssertEqual(out[0].speaker, .them) // no overlap keeps `them`, never them-0
    }

    func test_applyDiarization_emptyInputsAreSafe() {
        XCTAssertEqual(applyDiarization(to: [], diarization: []).count, 0)
    }

    func test_applyDiarization_partialOverlapPicksGreater() {
        // segment 0..10 overlaps cluster 7 for 2s and cluster 3 for 8s -> cluster 3 wins
        let out = applyDiarization(to: [them(0, 10)],
                                   diarization: [DiarizationSegment(speaker: 7, start: 0, end: 2),
                                                 DiarizationSegment(speaker: 3, start: 2, end: 10)])
        XCTAssertEqual(out[0].speaker, .themSpeaker(1)) // cluster 3 is the only labelled one here
    }
}
