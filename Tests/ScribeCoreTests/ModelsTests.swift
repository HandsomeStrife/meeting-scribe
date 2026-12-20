import XCTest
@testable import ScribeCore

final class ModelsTests: XCTestCase {
    func test_speakerLabel_wireValues() {
        XCTAssertEqual(SpeakerLabel.me.wireValue, "me")
        XCTAssertEqual(SpeakerLabel.them.wireValue, "them")
        XCTAssertEqual(SpeakerLabel.themSpeaker(2).wireValue, "them-2")
    }

    func test_speakerLabel_codableRoundTripsThroughString() throws {
        let data = try JSONEncoder().encode([SpeakerLabel.themSpeaker(1)])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "[\"them-1\"]")
        XCTAssertEqual(try JSONDecoder().decode([SpeakerLabel].self, from: data), [.themSpeaker(1)])
    }

    func test_metadata_omitsNilParticipantsAndUsesSnakeCase() throws {
        let m = MeetingMetadata.fixtureWithoutParticipants()
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as! [String: Any]
        XCTAssertNotNil(obj["schema_version"])
        XCTAssertNotNil(obj["duration_seconds"])
        XCTAssertNil(obj["participants"])
        XCTAssertNil(obj["calendar_event"])
    }
}

extension MeetingMetadata {
    static func fixtureWithoutParticipants() -> MeetingMetadata {
        MeetingMetadata(
            schemaVersion: 1,
            meetingID: "20261220-140305-catch-up-saara-and-dan",
            title: "Catch-up: Saara and Dan",
            titleSource: "calendar",
            sourceApp: SourceApp(name: "Google Chrome", bundleID: "com.google.Chrome"),
            platformGuess: "google-meet",
            startedAt: Date(timeIntervalSince1970: 1_797_600_000),
            endedAt: Date(timeIntervalSince1970: 1_797_603_307),
            durationSeconds: 3307,
            speakerCountThem: 2,
            micDevice: "MacBook Pro Microphone",
            participants: nil,
            calendarEvent: nil,
            appVersion: "0.1.0",
            host: "dans-macbook"
        )
    }
}
