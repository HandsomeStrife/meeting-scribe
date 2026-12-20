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

    func test_parse_badSeconds_throws() {
        XCTAssertThrowsError(try parseRecordArguments(["--app", "x", "--seconds", "soon"]))
    }

    func test_parse_unknownFlag_throws() {
        XCTAssertThrowsError(try parseRecordArguments(["--app", "x", "--wat", "1"]))
    }
}
