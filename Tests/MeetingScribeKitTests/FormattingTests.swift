import XCTest
@testable import MeetingScribeKit

final class FormattingTests: XCTestCase {
    func test_formatElapsed() {
        XCTAssertEqual(formatElapsed(0), "0:00")
        XCTAssertEqual(formatElapsed(5), "0:05")
        XCTAssertEqual(formatElapsed(65), "1:05")
        XCTAssertEqual(formatElapsed(3661), "61:01")
    }

    func test_formatDuration() {
        XCTAssertEqual(formatDuration(seconds: 59), "59s")
        XCTAssertEqual(formatDuration(seconds: 60), "1m")
        XCTAssertEqual(formatDuration(seconds: 3660), "61m")
    }
}
