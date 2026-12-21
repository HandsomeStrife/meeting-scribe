import Foundation

/// A one-line view of a recorded meeting, for the menu-bar history list.
public struct MeetingSummary: Equatable, Sendable {
    public let meetingID: String
    public let title: String
    public let startedAt: Date
    public let durationSeconds: Int
    public let speakerCountThem: Int
    public let deliveryState: DeliveryState
    public let folder: URL

    public init(meetingID: String, title: String, startedAt: Date, durationSeconds: Int,
                speakerCountThem: Int, deliveryState: DeliveryState, folder: URL) {
        self.meetingID = meetingID
        self.title = title
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
        self.speakerCountThem = speakerCountThem
        self.deliveryState = deliveryState
        self.folder = folder
    }
}

/// Decoder matching `scribeJSONEncoder` (ISO 8601 dates), for reading back contract files.
public func scribeJSONDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
}

/// List recorded meetings under a base directory, newest first. Each meeting is a subfolder
/// holding a `meta.json`; a folder whose metadata is missing or undecodable is skipped rather
/// than failing the whole list. Dotfiles and the `.staging` directory are ignored.
public func listMeetings(inBaseDirectory baseDirectory: URL) -> [MeetingSummary] {
    let fm = FileManager.default
    guard let entries = try? fm.contentsOfDirectory(
        at: baseDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
        return []
    }
    let decoder = scribeJSONDecoder()
    var summaries: [MeetingSummary] = []
    for folder in entries {
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
              let meta = try? decoder.decode(MeetingMetadata.self, from: data) else { continue }
        let state = readStatus(inFolder: folder)?.state ?? .local
        summaries.append(MeetingSummary(
            meetingID: meta.meetingID, title: meta.title, startedAt: meta.startedAt,
            durationSeconds: meta.durationSeconds, speakerCountThem: meta.speakerCountThem,
            deliveryState: state, folder: folder))
    }
    return summaries.sorted { $0.startedAt > $1.startedAt }
}
