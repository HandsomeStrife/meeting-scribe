import Foundation

/// Delivers a finished meeting folder somewhere. The destination (SSH host or local
/// folder) decides the concrete executor; the queue-draining code only needs this.
public protocol MeetingDelivery: Sendable {
    func deliver(meetingFolder: URL, meetingID: String) async throws
}

/// Where a finished meeting is delivered. Resolved from settings at drain time, not stored
/// per queued item, so switching modes applies to everything pending.
public enum DeliveryDestination: Equatable, Sendable {
    case ssh(DeliveryTarget)
    case localFolder(URL)
}

/// The two in-base paths a local delivery cares about: the final folder, and a dot-prefixed
/// staging sibling inside the base (used only when the base is on its own volume). Names only;
/// the executor decides where staging actually lives.
public struct LocalDeliveryLayout: Equatable {
    public let finalFolder: URL
    public let inBaseStagingFolder: URL

    public init(base: URL, meetingID: String) {
        self.finalFolder = base.appendingPathComponent(meetingID, isDirectory: true)
        self.inBaseStagingFolder = base.appendingPathComponent(".scribe-staging-\(meetingID)", isDirectory: true)
    }
}

/// Resolve the delivery destination from settings. Local mode with an empty path is
/// unconfigured (`nil`): the caller leaves meetings queued rather than failing them against
/// a path the user has not chosen yet.
public func resolveDeliveryDestination(mode: String, host: String, path: String,
                                       sshConfigPath: String?, identityFile: String?,
                                       localFolderPath: String) -> DeliveryDestination? {
    if mode == "local" {
        let trimmed = localFolderPath.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return .localFolder(URL(fileURLWithPath: trimmed))
    }
    return .ssh(DeliveryTarget(hostAlias: host, basePath: path,
                               sshConfigPath: sshConfigPath, identityFile: identityFile))
}
