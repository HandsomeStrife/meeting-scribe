import XCTest
@testable import ScribeCore

final class StickyContextTests: XCTestCase {
    private let meet = DetectedMeeting(bundleID: "com.brave.Browser", title: "Call", platform: .googleMeet)

    func test_detectedMeetingUsedWhenPresent() {
        let eff = effectiveMeeting(detected: meet, active: nil, runningBundleIDs: ["com.brave.Browser"], denyList: [])
        XCTAssertEqual(eff, meet)
    }

    func test_activeMeetingSustainedWhenDetectionLostButAppStillRunning() {
        // User tabbed away: classifier now returns nil, but the meeting's app is still running.
        let eff = effectiveMeeting(detected: nil, active: meet, runningBundleIDs: ["com.brave.Browser", "com.apple.Notes"], denyList: [])
        XCTAssertEqual(eff, meet)
    }

    func test_activeMeetingNotSustainedWhenAppGone() {
        let eff = effectiveMeeting(detected: nil, active: meet, runningBundleIDs: ["com.apple.Notes"], denyList: [])
        XCTAssertNil(eff)
    }

    func test_activeMeetingNotSustainedWhenDenied() {
        let eff = effectiveMeeting(detected: nil, active: meet, runningBundleIDs: ["com.brave.Browser"], denyList: ["com.brave.Browser"])
        XCTAssertNil(eff)
    }
}
