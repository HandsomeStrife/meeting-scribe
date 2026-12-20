import Foundation

/// Who spoke a segment. Serialises as a single wire string: "me", "them", or "them-N".
public enum SpeakerLabel: Codable, Equatable, Sendable {
    case me
    case them
    case themSpeaker(Int)

    public var wireValue: String {
        switch self {
        case .me: return "me"
        case .them: return "them"
        case .themSpeaker(let n): return "them-\(n)"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "me": self = .me
        case "them": self = .them
        default:
            guard raw.hasPrefix("them-"), let n = Int(raw.dropFirst("them-".count)) else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath,
                          debugDescription: "Unrecognised speaker label \"\(raw)\""))
            }
            self = .themSpeaker(n)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wireValue)
    }
}

/// A transcription segment straight from whisper, before it is given a speaker.
public struct RawSegment: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String
    public let avgLogprob: Double

    public init(start: Double, end: Double, text: String, avgLogprob: Double) {
        self.start = start
        self.end = end
        self.text = text
        self.avgLogprob = avgLogprob
    }
}

/// A labelled transcript segment, as written to transcript.json.
public struct TranscriptSegment: Codable, Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let speaker: SpeakerLabel
    public let text: String
    public let confidence: Double?

    public init(start: Double, end: Double, speaker: SpeakerLabel, text: String, confidence: Double?) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
        self.confidence = confidence
    }
}

/// The structured transcript document (transcript.json).
public struct TranscriptDocument: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let meetingID: String
    public let segments: [TranscriptSegment]

    public init(schemaVersion: Int, meetingID: String, segments: [TranscriptSegment]) {
        self.schemaVersion = schemaVersion
        self.meetingID = meetingID
        self.segments = segments
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case meetingID = "meeting_id"
        case segments
    }
}

/// A meeting attendee, from the matched calendar event.
public struct Participant: Codable, Equatable, Sendable {
    public let name: String
    public let email: String?
    public let isSelf: Bool
    public let organizer: Bool

    public init(name: String, email: String?, isSelf: Bool, organizer: Bool) {
        self.name = name
        self.email = email
        self.isSelf = isSelf
        self.organizer = organizer
    }

    enum CodingKeys: String, CodingKey {
        case name
        case email
        case isSelf = "self"
        case organizer
    }
}

/// A reference to the calendar event a meeting was matched against.
public struct CalendarEventRef: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let matchedBy: String

    public init(id: String, title: String, matchedBy: String) {
        self.id = id
        self.title = title
        self.matchedBy = matchedBy
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case matchedBy = "matched_by"
    }
}

/// The app that was holding the microphone when the meeting was detected.
public struct SourceApp: Codable, Equatable, Sendable {
    public let name: String
    public let bundleID: String

    public init(name: String, bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }

    enum CodingKeys: String, CodingKey {
        case name
        case bundleID = "bundle_id"
    }
}

/// The per-meeting metadata (meta.json). Optional fields are omitted when nil.
public struct MeetingMetadata: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let meetingID: String
    public let title: String
    public let titleSource: String
    public let sourceApp: SourceApp
    public let platformGuess: String
    public let startedAt: Date
    public let endedAt: Date
    public let durationSeconds: Int
    public let speakerCountThem: Int
    public let micDevice: String
    public let participants: [Participant]?
    public let calendarEvent: CalendarEventRef?
    public let appVersion: String
    public let host: String

    public init(
        schemaVersion: Int,
        meetingID: String,
        title: String,
        titleSource: String,
        sourceApp: SourceApp,
        platformGuess: String,
        startedAt: Date,
        endedAt: Date,
        durationSeconds: Int,
        speakerCountThem: Int,
        micDevice: String,
        participants: [Participant]?,
        calendarEvent: CalendarEventRef?,
        appVersion: String,
        host: String
    ) {
        self.schemaVersion = schemaVersion
        self.meetingID = meetingID
        self.title = title
        self.titleSource = titleSource
        self.sourceApp = sourceApp
        self.platformGuess = platformGuess
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = durationSeconds
        self.speakerCountThem = speakerCountThem
        self.micDevice = micDevice
        self.participants = participants
        self.calendarEvent = calendarEvent
        self.appVersion = appVersion
        self.host = host
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case meetingID = "meeting_id"
        case title
        case titleSource = "title_source"
        case sourceApp = "source_app"
        case platformGuess = "platform_guess"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case durationSeconds = "duration_seconds"
        case speakerCountThem = "speaker_count_them"
        case micDevice = "mic_device"
        case participants
        case calendarEvent = "calendar_event"
        case appVersion = "app_version"
        case host
    }
}
