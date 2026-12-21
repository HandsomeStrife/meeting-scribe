import XCTest
@testable import ScribeCore

final class DeliveryDriverTests: XCTestCase {
    func test_drain_deliversDueRemovesFromQueue() {
        var q = DeliveryQueue()
        q.enqueue(PendingDelivery(meetingID: "ok", folder: URL(fileURLWithPath: "/tmp/ok"),
                                  attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 0)))
        let events = drainDueDeliveries(queue: &q, now: Date(timeIntervalSince1970: 10)) { _ in .delivered }
        XCTAssertEqual(events.map(\.outcome), [.delivered])
        XCTAssertEqual(events.first?.newState, .delivered)
        XCTAssertTrue(q.all.isEmpty)
    }

    func test_drain_failedBacksOffAndStays() {
        var q = DeliveryQueue()
        let now = Date(timeIntervalSince1970: 100)
        q.enqueue(PendingDelivery(meetingID: "x", folder: URL(fileURLWithPath: "/tmp/x"),
                                  attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 0)))
        let events = drainDueDeliveries(queue: &q, now: now) { _ in .failed("timeout") }
        XCTAssertEqual(events.first?.newState, .failed)
        XCTAssertEqual(events.first?.attempts, 1)
        XCTAssertEqual(q.all.first?.attempts, 1)
        XCTAssertEqual(q.all.first?.nextAttemptAt, now.addingTimeInterval(deliveryBackoff(attempts: 1)))
        XCTAssertTrue(q.due(now: now).isEmpty)
    }

    func test_drain_skipsNotDue() {
        var q = DeliveryQueue()
        q.enqueue(PendingDelivery(meetingID: "later", folder: URL(fileURLWithPath: "/tmp/l"),
                                  attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 10_000)))
        var called = false
        let events = drainDueDeliveries(queue: &q, now: Date(timeIntervalSince1970: 1)) { _ in called = true; return .delivered }
        XCTAssertFalse(called)
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(q.all.count, 1)
    }
}
