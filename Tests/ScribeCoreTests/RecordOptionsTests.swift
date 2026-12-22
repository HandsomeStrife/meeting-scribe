import XCTest
import Foundation
@testable import ScribeCore

final class RecordOptionsTests: XCTestCase {
    func test_parse_requiresApp() {
        XCTAssertThrowsError(try parseRecordArguments([]))
        XCTAssertThrowsError(try parseRecordArguments(["--title", "Hi"]))
    }

    func test_parse_minimal() throws {
        let o = try parseRecordArguments(["--app", "com.google.Chrome"])
        XCTAssertEqual(o.appBundleID, "com.google.Chrome")
        XCTAssertNil(o.seconds)
        XCTAssertNil(o.title)
        XCTAssertNil(o.modelPath)
        XCTAssertNil(o.outDirectory)
    }

    func test_parse_allOptions() throws {
        let o = try parseRecordArguments(
            ["--app", "x", "--title", "Hi", "--seconds", "30", "--out", "/tmp/o", "--model", "/m/model.bin"])
        XCTAssertEqual(o.appBundleID, "x")
        XCTAssertEqual(o.title, "Hi")
        XCTAssertEqual(o.seconds, 30)
        XCTAssertEqual(o.outDirectory, URL(fileURLWithPath: "/tmp/o"))
        XCTAssertEqual(o.modelPath, URL(fileURLWithPath: "/m/model.bin"))
    }

    func test_parse_stage2Defaults() throws {
        let o = try parseRecordArguments(["--app", "x"])
        XCTAssertTrue(o.diarize)
        XCTAssertTrue(o.useCalendar)
        XCTAssertFalse(o.deliver)
        XCTAssertEqual(o.destinationHost, "cerberus")
        XCTAssertEqual(o.destinationPath, "/srv/apps/transcripts/storage/incoming")
        XCTAssertNil(o.sshConfigPath)
        XCTAssertNil(o.identityFile)
    }

    func test_parse_stage2Flags() throws {
        let o = try parseRecordArguments(
            ["--app", "x", "--no-diarize", "--no-calendar", "--deliver",
             "--dest-host", "box", "--dest-path", "/data/in",
             "--ssh-config", "/c/config", "--identity", "/c/id"])
        XCTAssertFalse(o.diarize)
        XCTAssertFalse(o.useCalendar)
        XCTAssertTrue(o.deliver)
        XCTAssertEqual(o.destinationHost, "box")
        XCTAssertEqual(o.destinationPath, "/data/in")
        XCTAssertEqual(o.sshConfigPath, "/c/config")
        XCTAssertEqual(o.identityFile, "/c/id")
    }

    func test_parse_badSeconds_throws() {
        XCTAssertThrowsError(try parseRecordArguments(["--app", "x", "--seconds", "soon"]))
    }

    func test_parse_unknownFlag_throws() {
        XCTAssertThrowsError(try parseRecordArguments(["--app", "x", "--wat", "1"]))
    }

    func test_deliverLocal_parsed() throws {
        let o = try parseRecordArguments(["--app", "com.x", "--deliver-local", "/Users/dan/Transcripts"])
        XCTAssertEqual(o.deliverLocalPath, "/Users/dan/Transcripts")
        XCTAssertFalse(o.deliver)
    }

    func test_deliverAndDeliverLocal_conflict() {
        XCTAssertThrowsError(try parseRecordArguments(["--app", "com.x", "--deliver", "--deliver-local", "/p"])) {
            XCTAssertEqual($0 as? RecordArgumentError, .conflictingDelivery)
        }
    }
}
