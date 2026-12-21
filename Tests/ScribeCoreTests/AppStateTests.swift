import XCTest
@testable import ScribeCore

final class AppStateTests: XCTestCase {
    func test_labels() {
        XCTAssertEqual(AppActivity.idle.label, "Idle")
        XCTAssertEqual(AppActivity.recording(since: Date()).label, "Recording")
        XCTAssertEqual(AppActivity.processing(meetingID: nil).label, "Transcribing")
        XCTAssertEqual(AppActivity.delivering.label, "Delivering")
        XCTAssertEqual(AppActivity.error("x").label, "Error")
    }

    func test_iconNamesAreDistinctAndNonEmpty() {
        let names = [AppActivity.idle, .recording(since: Date()), .processing(meetingID: nil),
                     .delivering, .error("x")].map(\.iconName)
        XCTAssertFalse(names.contains(where: \.isEmpty))
        XCTAssertEqual(Set(names).count, names.count)
    }

    func test_recordingEqualityDependsOnDate() {
        let d1 = Date(timeIntervalSince1970: 1)
        let d2 = Date(timeIntervalSince1970: 2)
        XCTAssertEqual(AppActivity.recording(since: d1), AppActivity.recording(since: d1))
        XCTAssertNotEqual(AppActivity.recording(since: d1), AppActivity.recording(since: d2))
    }

    func test_armedStateHasListeningLabelAndDistinctIcon() {
        XCTAssertEqual(AppActivity.armed.label, "Listening")
        XCTAssertFalse(AppActivity.armed.iconName.isEmpty)
        let others = [AppActivity.idle, .recording(since: Date()), .processing(meetingID: nil),
                      .delivering, .error("x")].map(\.iconName)
        XCTAssertFalse(others.contains(AppActivity.armed.iconName))
    }

    func test_shouldDiscardShort() {
        XCTAssertTrue(shouldDiscardShort(true))
        XCTAssertFalse(shouldDiscardShort(false))
    }

    func test_shouldAutoStop_onlyActsOnAutoStartedRecording() {
        XCTAssertTrue(shouldAutoStop(isRecording: true, autoStarted: true))
        XCTAssertFalse(shouldAutoStop(isRecording: true, autoStarted: false)) // manual recording: hands off
        XCTAssertFalse(shouldAutoStop(isRecording: false, autoStarted: true))
    }
}
