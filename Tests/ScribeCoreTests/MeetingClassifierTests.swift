import XCTest
@testable import ScribeCore

final class MeetingClassifierTests: XCTestCase {
    func test_classify_googleMeetTabDetected() {
        let tab = BrowserTab(bundleID: "com.brave.Browser", url: "https://meet.google.com/abc-defg-hij", title: "Catch-up - Google Meet")
        let m = classifyMeeting(frontTab: tab, runningBundleIDs: ["com.brave.Browser"], denyList: [])
        XCTAssertEqual(m?.platform, .googleMeet)
        XCTAssertEqual(m?.bundleID, "com.brave.Browser")
        XCTAssertEqual(m?.title, "Catch-up - Google Meet")
    }
    func test_classify_nonMeetingTabIsNil() {
        let tab = BrowserTab(bundleID: "com.brave.Browser", url: "https://news.ycombinator.com", title: "Hacker News")
        XCTAssertNil(classifyMeeting(frontTab: tab, runningBundleIDs: ["com.brave.Browser"], denyList: []))
    }
    func test_classify_nativeZoomRunningDetectedWithoutTab() {
        let m = classifyMeeting(frontTab: nil, runningBundleIDs: ["us.zoom.xos"], denyList: [])
        XCTAssertEqual(m?.platform, .zoom)
    }
    func test_classify_deniedAppNeverDetected() {
        let tab = BrowserTab(bundleID: "com.brave.Browser", url: "https://meet.google.com/x", title: "x")
        XCTAssertNil(classifyMeeting(frontTab: tab, runningBundleIDs: ["com.brave.Browser"], denyList: ["com.brave.Browser"]))
    }
    func test_classify_teamsUrlDetected() {
        let tab = BrowserTab(bundleID: "com.google.Chrome", url: "https://teams.microsoft.com/l/meetup-join/x", title: "Meeting | Microsoft Teams")
        XCTAssertEqual(classifyMeeting(frontTab: tab, runningBundleIDs: ["com.google.Chrome"], denyList: [])?.platform, .teams)
    }
}
