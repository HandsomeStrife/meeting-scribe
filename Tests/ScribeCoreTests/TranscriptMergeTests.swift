import XCTest
import Foundation
@testable import ScribeCore

final class TranscriptMergeTests: XCTestCase {
    func test_labelSegments_trimsDropsEmptyAndSetsConfidence() {
        let raw = [RawSegment(start: 0, end: 1, text: "  hello ", avgLogprob: -0.2),
                   RawSegment(start: 1, end: 2, text: "   ", avgLogprob: -0.1)]
        let out = labelSegments(raw, as: .me)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].text, "hello")
        XCTAssertEqual(out[0].speaker, .me)
        XCTAssertEqual(out[0].confidence!, exp(-0.2), accuracy: 1e-9)
    }

    func test_merge_sortsByStart_meBeforeThemOnTie_stable() {
        let me = [TranscriptSegment(start: 0, end: 1, speaker: .me, text: "a", confidence: nil)]
        let them = [TranscriptSegment(start: 0, end: 1, speaker: .them, text: "b", confidence: nil),
                    TranscriptSegment(start: 2, end: 3, speaker: .them, text: "c", confidence: nil)]
        XCTAssertEqual(mergeTranscript(me: me, them: them).map(\.text), ["a", "b", "c"])
    }
}
