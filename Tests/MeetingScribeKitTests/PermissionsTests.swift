import XCTest
@testable import MeetingScribeKit

final class PermissionsTests: XCTestCase {
    func test_everyKindHasTitleAndSettingsURL() {
        for kind in PermissionKind.allCases {
            XCTAssertFalse(kind.title.isEmpty, "\(kind) has empty title")
            XCTAssertEqual(kind.settingsURL.scheme, "x-apple.systempreferences",
                           "\(kind) settings URL is not a System Settings deep link")
        }
    }

    func test_kindsAreDistinct() {
        XCTAssertEqual(Set(PermissionKind.allCases.map(\.title)).count, PermissionKind.allCases.count)
    }
}
