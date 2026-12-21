import XCTest
@testable import MeetingScribeKit

final class SalvageTests: XCTestCase {
    func test_salvage_movesTempIntoRecordingsAndReturnsPath() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("scribe-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        try Data("mic".utf8).write(to: temp.appendingPathComponent("mic.wav"))
        try Data("them".utf8).write(to: temp.appendingPathComponent("them.wav"))
        let recordings = fm.temporaryDirectory.appendingPathComponent("rec-\(UUID())", isDirectory: true)
        defer { try? fm.removeItem(at: recordings); try? fm.removeItem(at: temp) }

        let rescued = try XCTUnwrap(salvageTempRecording(from: temp, into: recordings,
                                                         now: Date(timeIntervalSince1970: 0)))
        XCTAssertTrue(rescued.lastPathComponent.hasPrefix("unprocessed-"))
        XCTAssertTrue(fm.fileExists(atPath: rescued.appendingPathComponent("mic.wav").path))
        XCTAssertTrue(fm.fileExists(atPath: rescued.appendingPathComponent("them.wav").path))
        XCTAssertFalse(fm.fileExists(atPath: temp.path), "temp should have been moved, not left in TMPDIR")
    }

    func test_salvage_missingTempReturnsNil() {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recordings = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(salvageTempRecording(from: temp, into: recordings))
    }
}
