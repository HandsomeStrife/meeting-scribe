import XCTest
@testable import ScribeCore

final class CalendarMatchTests: XCTestCase {

    private func date(_ s: Double) -> Date { Date(timeIntervalSinceReferenceDate: s) }

    private func event(_ id: String, _ title: String, _ start: Double, _ end: Double) -> CandidateEvent {
        CandidateEvent(id: id, title: title, start: date(start), end: date(end), participants: [])
    }

    func test_select_prefersGreatestOverlap() {
        let a = event("a", "Standup", 0, 600)
        let b = event("b", "Catch-up", 300, 3600)
        let pick = selectCalendarEvent([a, b], meetingStart: date(400), meetingEnd: date(3500), hintTitle: nil)
        XCTAssertEqual(pick?.id, "b")
    }

    func test_select_tieBrokenByTitleSimilarity() {
        // both overlap the window identically (0..1000); hintTitle picks the closer title
        let a = event("a", "Budget review", 0, 1000)
        let b = event("b", "Catch-up with Saara", 0, 1000)
        let pick = selectCalendarEvent([a, b], meetingStart: date(0), meetingEnd: date(1000),
                                       hintTitle: "catch up saara")
        XCTAssertEqual(pick?.id, "b")
    }

    func test_select_noOverlapReturnsNil() {
        XCTAssertNil(selectCalendarEvent([event("a", "x", 0, 60)],
                                         meetingStart: date(1000), meetingEnd: date(2000), hintTitle: nil))
    }

    func test_select_emptyCandidatesReturnsNil() {
        XCTAssertNil(selectCalendarEvent([], meetingStart: date(0), meetingEnd: date(100), hintTitle: nil))
    }
}
