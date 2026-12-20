import XCTest
import EventKit
@testable import ScribeCalendar
import ScribeCore

final class EventKitCalendarSourceTests: XCTestCase {

    func test_candidates_withAccess_returnsWithoutThrowing() async throws {
        try XCTSkipUnless(EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                          "calendar full access not granted")
        let source = EventKitCalendarSource()
        let now = Date()
        let events = try await source.candidates(from: now.addingTimeInterval(-86_400),
                                                 to: now.addingTimeInterval(86_400))
        // Each mapped event has a non-empty title and start <= end.
        for e in events {
            XCTAssertFalse(e.title.isEmpty)
            XCTAssertLessThanOrEqual(e.start, e.end)
        }
    }
}
