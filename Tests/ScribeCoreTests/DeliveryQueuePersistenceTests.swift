import XCTest
@testable import ScribeCore

final class DeliveryQueuePersistenceTests: XCTestCase {
    func test_queue_savesAndLoadsRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var q = DeliveryQueue()
        q.enqueue(PendingDelivery(meetingID: "m1", folder: URL(fileURLWithPath: "/tmp/m1"),
                                  attempts: 1, nextAttemptAt: Date(timeIntervalSince1970: 1000)))
        try saveDeliveryQueue(q, to: url)
        XCTAssertEqual(loadDeliveryQueue(from: url), q)
    }

    func test_loadQueue_missingFileIsEmpty() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        XCTAssertEqual(loadDeliveryQueue(from: url).all.count, 0)
    }

    func test_loadQueue_corruptFileIsEmpty() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{ broken".utf8).write(to: url)
        XCTAssertEqual(loadDeliveryQueue(from: url).all.count, 0)
    }
}
