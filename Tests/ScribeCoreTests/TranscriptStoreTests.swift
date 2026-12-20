import XCTest
import Foundation
@testable import ScribeCore

final class TranscriptStoreTests: XCTestCase {
    private var doc: TranscriptDocument {
        TranscriptDocument(schemaVersion: 1, meetingID: "20261220-140305-test",
                           segments: [TranscriptSegment(start: 0, end: 1, speaker: .me, text: "hi", confidence: 0.9)])
    }

    private var meta: MeetingMetadata {
        MeetingMetadata(
            schemaVersion: 1, meetingID: "20261220-140305-test", title: "Test",
            titleSource: "fallback-timestamp",
            sourceApp: SourceApp(name: "Google Chrome", bundleID: "com.google.Chrome"),
            platformGuess: "unknown", startedAt: Date(timeIntervalSince1970: 1_797_600_000),
            endedAt: Date(timeIntervalSince1970: 1_797_600_060), durationSeconds: 60,
            speakerCountThem: 1, micDevice: "Mic", participants: nil, calendarEvent: nil,
            appVersion: "0.1.0", host: "host")
    }

    func test_write_createsAllFilesAndRoundTrips() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let url = try TranscriptStore(baseDirectory: base).write(document: doc, metadata: meta, markdown: "# x")
        for name in ["transcript.json", "transcript.md", "meta.json", "status.json"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path), "\(name) missing")
        }
        let back = try JSONDecoder().decode(TranscriptDocument.self,
                   from: Data(contentsOf: url.appendingPathComponent("transcript.json")))
        XCTAssertEqual(back, doc)
    }

    func test_write_toUnwritableBase_throwsAndLeavesNothing() throws {
        let base = URL(fileURLWithPath: "/System/thisshouldnotbewritable-\(UUID().uuidString)")
        XCTAssertThrowsError(try TranscriptStore(baseDirectory: base).write(document: doc, metadata: meta, markdown: "x"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.path))
    }
}
