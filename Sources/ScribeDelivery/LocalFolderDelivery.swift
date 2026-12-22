import Foundation
import ScribeCore

/// Delivers a finished meeting folder to a local directory, preserving the drop-folder
/// contract: the three files staged then atomically revealed, `.complete` written last.
///
/// The chosen base is expected to sit inside a synced tree (Dropbox, iCloud, a work file
/// share) that carries the folder onward, so two things matter: partial state must never
/// sync, and the revealed folder must contain `.complete`. Staging therefore lives outside
/// the base, under `stagingRoot`, whenever the two share a volume (the common case, giving a
/// same-volume atomic rename on reveal); when the base is on a different volume, staging
/// falls back to a dot-prefixed sibling inside the base so the reveal stays atomic.
public struct LocalFolderDelivery: MeetingDelivery, Sendable {
    private static let contractFiles = ["transcript.md", "transcript.json", "meta.json"]

    private let base: URL
    private let stagingRoot: URL
    private let useInBaseStaging: @Sendable (URL, URL) -> Bool

    /// - Parameter useInBaseStaging: decides whether to stage inside the base (a dot-sibling)
    ///   rather than under `stagingRoot`. Defaults to true when `base` and `stagingRoot` are
    ///   not on the same volume, so a cross-volume reveal is never a slow, non-atomic copy.
    public init(base: URL, stagingRoot: URL,
                useInBaseStaging: (@Sendable (URL, URL) -> Bool)? = nil) {
        self.base = base
        self.stagingRoot = stagingRoot
        self.useInBaseStaging = useInBaseStaging ?? { b, r in !LocalFolderDelivery.sameVolume(b, r) }
    }

    public func deliver(meetingFolder: URL, meetingID: String) async throws {
        // Validate the three contract files up front (same error as the SSH path).
        let files: [URL] = try Self.contractFiles.map {
            let url = meetingFolder.appendingPathComponent($0)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw DeliveryError.missingFile($0)
            }
            return url
        }

        let layout = LocalDeliveryLayout(base: base, meetingID: meetingID)
        let staging = useInBaseStaging(base, stagingRoot)
            ? layout.inBaseStagingFolder
            : stagingRoot.appendingPathComponent(meetingID, isDirectory: true)

        do {
            let fm = FileManager.default
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            // Clear any stale staging from a prior failed attempt, then stage fresh.
            if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for src in files {
                try fm.copyItem(at: src, to: staging.appendingPathComponent(src.lastPathComponent))
            }
            // `.complete` written last, so the folder is revealed as a complete unit.
            try Data().write(to: staging.appendingPathComponent(".complete"), options: .atomic)

            // Reveal atomically: replace an existing final folder, else a plain rename.
            if fm.fileExists(atPath: layout.finalFolder.path) {
                _ = try fm.replaceItemAt(layout.finalFolder, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: layout.finalFolder)
            }
        } catch let error as DeliveryError {
            throw error
        } catch {
            throw DeliveryError.localFailure(path: base.path, underlying: String(describing: error))
        }
    }

    /// Whether two URLs resolve to the same mounted volume.
    private static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        func volumeID(_ url: URL) -> (any NSCopying & Sendable)? {
            // Walk up to the nearest existing ancestor: an as-yet-uncreated base still
            // reports the volume of the directory it will live in.
            var probe = url
            let fm = FileManager.default
            while !fm.fileExists(atPath: probe.path) {
                let parent = probe.deletingLastPathComponent()
                if parent.path == probe.path { break }
                probe = parent
            }
            return (try? probe.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier
        }
        guard let va = volumeID(a) as? NSObject, let vb = volumeID(b) as? NSObject else { return false }
        return va == vb
    }
}
