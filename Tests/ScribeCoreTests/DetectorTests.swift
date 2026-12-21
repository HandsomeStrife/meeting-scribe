import XCTest
@testable import ScribeCore

final class DetectorTests: XCTestCase {
    private func t(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: s) }

    func test_startsOnlyAfterDebounce() {
        var d = Detector()
        let m = DetectedMeeting(bundleID: "b", title: nil, platform: .googleMeet)
        XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(0)), .none)
        XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(19)), .none)
        XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(20)), .start(m))
        XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(25)), .none) // start fires once
    }
    func test_micLiveWithoutMeetingNeverStarts() {
        var d = Detector()
        XCTAssertEqual(d.update(micLive: true, meeting: nil, now: t(0)), .none)
        XCTAssertEqual(d.update(micLive: true, meeting: nil, now: t(100)), .none)
    }
    func test_meetingWithoutMicNeverStarts() {
        var d = Detector()
        let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
        XCTAssertEqual(d.update(micLive: false, meeting: m, now: t(0)), .none)
        XCTAssertEqual(d.update(micLive: false, meeting: m, now: t(100)), .none)
    }
    func test_briefBlipResetsStartTimer() {
        var d = Detector()
        let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
        _ = d.update(micLive: true, meeting: m, now: t(0))
        XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(10)), .none) // reset
        XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(25)), .none)     // only 15s in
        XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(30)), .start(m)) // 20s since t(10)
    }
    func test_stopsAfterStopDebounce_longEnough() {
        var d = Detector()
        let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
        _ = d.update(micLive: true, meeting: m, now: t(0))
        _ = d.update(micLive: true, meeting: m, now: t(20)) // start at t20
        XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(120)), .none)
        XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(150)), .stop(durationTooShort: false))
    }
    func test_stopReportsTooShortUnderMinLength() {
        var d = Detector()
        let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
        _ = d.update(micLive: true, meeting: m, now: t(0))
        _ = d.update(micLive: true, meeting: m, now: t(20))  // start at t20
        _ = d.update(micLive: false, meeting: nil, now: t(30))
        XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(60)), .stop(durationTooShort: true)) // 40s < 60s
    }
}
