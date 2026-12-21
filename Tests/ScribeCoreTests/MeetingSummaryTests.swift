import XCTest
@testable import ScribeCore

final class MeetingSummaryTests: XCTestCase {
    private func makeMeetingFolder(in base: URL, id: String, title: String, start: Date,
                                   status: DeliveryState?) throws -> URL {
        let folder = base.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let meta = MeetingMetadata(
            schemaVersion: 1, meetingID: id, title: title, titleSource: "argument",
            sourceApp: SourceApp(name: "a", bundleID: "a"), platformGuess: "unknown",
            startedAt: start, endedAt: start.addingTimeInterval(60), durationSeconds: 60,
            speakerCountThem: 2, micDevice: "d", participants: nil, calendarEvent: nil,
            appVersion: "0.1.0", host: "h")
        try scribeJSONEncoder().encode(meta).write(to: folder.appendingPathComponent("meta.json"))
        if let status { try writeStatus(StatusDoc(state: status), toFolder: folder) }
        return folder
    }

    func test_listMeetings_readsValidSkipsBrokenSortsDesc() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        _ = try makeMeetingFolder(in: base, id: "20261221-100000-older", title: "Older",
                                  start: Date(timeIntervalSince1970: 1000), status: .delivered)
        _ = try makeMeetingFolder(in: base, id: "20261221-120000-newer", title: "Newer",
                                  start: Date(timeIntervalSince1970: 5000), status: .failed)
        // A broken folder: meta.json present but not decodable.
        let broken = base.appendingPathComponent("20261221-110000-broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: broken.appendingPathComponent("meta.json"))
        // A staging dir that must be ignored.
        try FileManager.default.createDirectory(at: base.appendingPathComponent(".staging"),
                                                withIntermediateDirectories: true)

        let list = listMeetings(inBaseDirectory: base)
        XCTAssertEqual(list.map(\.meetingID), ["20261221-120000-newer", "20261221-100000-older"])
        XCTAssertEqual(list.first?.title, "Newer")
        XCTAssertEqual(list.first?.deliveryState, .failed)
        XCTAssertEqual(list.last?.deliveryState, .delivered)
    }

    func test_listMeetings_defaultsDeliveryStateToLocalWhenNoStatus() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        _ = try makeMeetingFolder(in: base, id: "20261221-100000-x", title: "X",
                                  start: Date(timeIntervalSince1970: 1000), status: nil)
        XCTAssertEqual(listMeetings(inBaseDirectory: base).first?.deliveryState, .local)
    }

    func test_listMeetings_missingBaseIsEmpty() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(listMeetings(inBaseDirectory: base).count, 0)
    }
}
