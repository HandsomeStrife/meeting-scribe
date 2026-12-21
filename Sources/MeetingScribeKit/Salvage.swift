import Foundation

/// A recording was captured but could not be processed. Never lose it: move the raw tracks
/// somewhere discoverable under the recordings directory and return the path, mirroring the
/// CLI's salvageRecording. Returns nil if there was nothing to move.
public func salvageTempRecording(from tempDir: URL, into recordingsDir: URL, now: Date = Date()) -> URL? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: tempDir.path) else { return nil }
    let stamp = DateFormatter()
    stamp.locale = Locale(identifier: "en_US_POSIX")
    stamp.dateFormat = "yyyyMMdd-HHmmss"
    let dest = recordingsDir.appendingPathComponent("unprocessed-\(stamp.string(from: now))", isDirectory: true)
    do {
        try fm.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        try fm.moveItem(at: tempDir, to: dest)
        return dest
    } catch {
        return nil
    }
}
