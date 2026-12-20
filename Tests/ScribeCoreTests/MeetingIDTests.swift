import XCTest
@testable import ScribeCore

final class MeetingIDTests: XCTestCase {
    private let gregorian = Calendar(identifier: .gregorian)
    private let london = TimeZone(identifier: "Europe/London")!

    func test_slugify_lowercasesHyphenatesCollapsesAndTrims() {
        XCTAssertEqual(slugify("Catch-up: Saara and Dan"), "catch-up-saara-and-dan")
        XCTAssertEqual(slugify("  Multiple   spaces!!  "), "multiple-spaces")
    }

    func test_makeMeetingID_formatsTimestampThenSlug() {
        let d = DateComponents(calendar: gregorian, timeZone: london,
                               year: 2026, month: 12, day: 20, hour: 14, minute: 3, second: 5).date!
        XCTAssertEqual(
            makeMeetingID(title: "Catch-up: Saara and Dan", start: d, calendar: gregorian, timeZone: london),
            "20261220-140305-catch-up-saara-and-dan")
    }

    func test_makeMeetingID_withoutTitle_hasNoTrailingSlug() {
        let d = DateComponents(calendar: gregorian, timeZone: london,
                               year: 2026, month: 12, day: 20, hour: 14, minute: 3, second: 5).date!
        XCTAssertEqual(makeMeetingID(title: nil, start: d, calendar: gregorian, timeZone: london),
                       "20261220-140305")
    }
}
