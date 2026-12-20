import XCTest
import Foundation
@testable import ScribeCore

final class MarkdownRendererTests: XCTestCase {
    private let london = TimeZone(identifier: "Europe/London")!
    private let gregorian = Calendar(identifier: .gregorian)

    private func fixtureMetadata() -> MeetingMetadata {
        let start = DateComponents(calendar: gregorian, timeZone: london,
                                   year: 2026, month: 12, day: 20, hour: 14, minute: 3, second: 5).date!
        let end = DateComponents(calendar: gregorian, timeZone: london,
                                 year: 2026, month: 12, day: 20, hour: 14, minute: 58, second: 12).date!
        return MeetingMetadata(
            schemaVersion: 1, meetingID: "20261220-140305-catch-up-saara-and-dan",
            title: "Catch-up: Saara and Dan", titleSource: "calendar",
            sourceApp: SourceApp(name: "Google Chrome", bundleID: "com.google.Chrome"),
            platformGuess: "google-meet", startedAt: start, endedAt: end,
            durationSeconds: 3307, speakerCountThem: 2, micDevice: "MacBook Pro Microphone",
            participants: nil, calendarEvent: nil, appVersion: "0.1.0", host: "dans-macbook")
    }

    func test_renderMarkdown_exactLayout() {
        let segments = [
            TranscriptSegment(start: 12, end: 14, speaker: .me, text: "Hi", confidence: nil),
            TranscriptSegment(start: 16, end: 18, speaker: .themSpeaker(1), text: "Hello", confidence: nil),
            TranscriptSegment(start: 20, end: 22, speaker: .themSpeaker(2), text: "Hey", confidence: nil),
        ]
        let expected = """
        # Catch-up: Saara and Dan
        2026-12-20 14:03 to 14:58 GMT · 55m · Google Meet

        [00:00:12] Me: Hi
        [00:00:16] Speaker 1: Hello
        [00:00:20] Speaker 2: Hey
        """
        XCTAssertEqual(renderMarkdown(metadata: fixtureMetadata(), segments: segments, timeZone: london), expected)
    }

    func test_hms_and_duration() {
        XCTAssertEqual(hms(12), "00:00:12")
        XCTAssertEqual(hms(3661), "01:01:01")
        XCTAssertEqual(humanDuration(3307), "55m")
        XCTAssertEqual(humanDuration(3907), "1h 05m")
    }

    func test_speakerDisplay() {
        XCTAssertEqual(speakerDisplayName(.me), "Me")
        XCTAssertEqual(speakerDisplayName(.them), "Them")
        XCTAssertEqual(speakerDisplayName(.themSpeaker(1)), "Speaker 1")
    }
}
