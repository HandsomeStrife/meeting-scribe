import XCTest
@testable import MeetingScribeKit

final class SettingsTests: XCTestCase {
    private var d: UserDefaults!
    private let suite = "MeetingScribeSettingsTests"

    override func setUp() {
        super.setUp()
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        d.removePersistentDomain(forName: suite)
        d = nil
        super.tearDown()
    }

    func test_deliveryMode_defaultsToSSH() {
        XCTAssertEqual(AppSettings(defaults: d).deliveryMode, "ssh")
    }

    func test_localFolderPath_defaultsEmpty() {
        XCTAssertEqual(AppSettings(defaults: d).localFolderPath, "")
    }

    func test_hasCompletedOnboarding_defaultsFalse() {
        XCTAssertFalse(AppSettings(defaults: d).hasCompletedOnboarding)
    }

    func test_roundTrips() {
        let s = AppSettings(defaults: d)
        s.deliveryMode = "local"
        s.localFolderPath = "/p"
        s.hasCompletedOnboarding = true
        let s2 = AppSettings(defaults: d)
        XCTAssertEqual(s2.deliveryMode, "local")
        XCTAssertEqual(s2.localFolderPath, "/p")
        XCTAssertTrue(s2.hasCompletedOnboarding)
    }
}
