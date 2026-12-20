import Foundation

/// The JSON encoder used for every contract file: pretty printed, deterministic key order,
/// and ISO 8601 dates so meta.json carries real timestamps rather than numbers.
public func scribeJSONEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    return encoder
}

/// Writes a finished meeting into `<baseDirectory>/<meeting_id>/` in the contract layout.
public struct TranscriptStore {
    public let baseDirectory: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    /// Writes transcript.json, transcript.md, meta.json and status.json atomically.
    /// Builds the folder in a staging directory and moves it into place, so a failure
    /// never leaves a half-written meeting folder behind. Returns the meeting folder URL.
    @discardableResult
    public func write(document: TranscriptDocument, metadata: MeetingMetadata, markdown: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)

        let target = baseDirectory.appendingPathComponent(metadata.meetingID, isDirectory: true)
        let staging = baseDirectory.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)

        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let encoder = scribeJSONEncoder()
            try encoder.encode(document).write(to: staging.appendingPathComponent("transcript.json"))
            try encoder.encode(metadata).write(to: staging.appendingPathComponent("meta.json"))
            try Data(markdown.utf8).write(to: staging.appendingPathComponent("transcript.md"))
            try encoder.encode(["state": "local"]).write(to: staging.appendingPathComponent("status.json"))

            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.moveItem(at: staging, to: target)
            return target
        } catch {
            try? fm.removeItem(at: staging)
            try? fm.removeItem(at: target)
            throw error
        }
    }
}
