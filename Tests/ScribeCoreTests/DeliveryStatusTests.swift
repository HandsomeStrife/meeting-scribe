import XCTest
@testable import ScribeCore

final class DeliveryStatusTests: XCTestCase {
    func test_statusDoc_encodesSnakeCaseAndRoundTrips() throws {
        let doc = StatusDoc(state: .failed, attempts: 2, lastError: "timeout")
        let data = try scribeJSONEncoder().encode(doc)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"last_error\""))
        XCTAssertTrue(json.contains("\"state\" : \"failed\""))
        let back = try JSONDecoder().decode(StatusDoc.self, from: data)
        XCTAssertEqual(back, doc)
    }

    func test_writeAndReadStatus_roundTripsInFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeStatus(StatusDoc(state: .delivered), toFolder: dir)
        XCTAssertEqual(readStatus(inFolder: dir)?.state, .delivered)
    }

    func test_readStatus_missingOrMalformedIsNil() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(readStatus(inFolder: dir))
        try Data("not json".utf8).write(to: dir.appendingPathComponent("status.json"))
        XCTAssertNil(readStatus(inFolder: dir))
    }

    func test_transcriptStoreWritesReadableStatus() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let meta = MeetingMetadata(
            schemaVersion: 1, meetingID: "20261221-000000-x", title: "X", titleSource: "argument",
            sourceApp: SourceApp(name: "a", bundleID: "a"), platformGuess: "unknown",
            startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 60),
            durationSeconds: 60, speakerCountThem: 0, micDevice: "d",
            participants: nil, calendarEvent: nil, appVersion: "0.1.0", host: "h")
        let doc = TranscriptDocument(schemaVersion: 1, meetingID: "20261221-000000-x", segments: [])
        let folder = try TranscriptStore(baseDirectory: base).write(document: doc, metadata: meta, markdown: "# X")
        XCTAssertEqual(readStatus(inFolder: folder)?.state, .local)
    }
}
