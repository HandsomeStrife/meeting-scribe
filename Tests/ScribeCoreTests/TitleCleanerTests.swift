import XCTest
@testable import ScribeCore

final class TitleCleanerTests: XCTestCase {
    func test_cleanTitle_stripsServiceSuffixes() {
        XCTAssertEqual(cleanMeetingTitle("Catch-up: Saara and Dan - Google Meet"), "Catch-up: Saara and Dan")
        XCTAssertEqual(cleanMeetingTitle("Weekly sync | Microsoft Teams"), "Weekly sync")
        XCTAssertEqual(cleanMeetingTitle("Zoom Meeting"), "Zoom Meeting")
    }

    func test_guessPlatform() {
        XCTAssertEqual(guessPlatform(fromURLOrTitle: "https://meet.google.com/abc-defg-hij"), .googleMeet)
        XCTAssertEqual(guessPlatform(fromURLOrTitle: "teams.microsoft.com/l/meetup"), .teams)
        XCTAssertEqual(guessPlatform(fromURLOrTitle: "random tab"), .unknown)
    }
}
