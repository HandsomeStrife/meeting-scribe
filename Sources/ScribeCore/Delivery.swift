import Foundation

/// Where and how to deliver a finished meeting folder over SSH.
public struct DeliveryTarget: Equatable, Sendable {
    public let hostAlias: String
    public let basePath: String
    public let sshConfigPath: String?
    public let identityFile: String?
    public let connectTimeoutSeconds: Int

    public init(hostAlias: String, basePath: String, sshConfigPath: String?,
                identityFile: String?, connectTimeoutSeconds: Int = 15) {
        self.hostAlias = hostAlias
        self.basePath = basePath
        self.sshConfigPath = sshConfigPath
        self.identityFile = identityFile
        self.connectTimeoutSeconds = connectTimeoutSeconds
    }
}

/// Common ssh/scp options: config file, identity, batch mode, connect timeout.
private func commonOptions(_ t: DeliveryTarget) -> [String] {
    var args: [String] = []
    if let config = t.sshConfigPath { args += ["-F", config] }
    if let identity = t.identityFile { args += ["-i", identity] }
    args += ["-o", "BatchMode=yes", "-o", "ConnectTimeout=\(t.connectTimeoutSeconds)"]
    return args
}

/// argv for `/usr/bin/ssh`: options, host, then the remote command as one word.
public func sshArguments(_ target: DeliveryTarget, remoteCommand: String) -> [String] {
    commonOptions(target) + [target.hostAlias, remoteCommand]
}

/// argv for `/usr/bin/scp`: options, the local files, then `host:remoteDirectory/`.
public func scpArguments(_ target: DeliveryTarget, localFiles: [URL], remoteDirectory: String) -> [String] {
    commonOptions(target) + localFiles.map(\.path) + ["\(target.hostAlias):\(remoteDirectory)/"]
}

/// Single-quote a POSIX path for safe interpolation into a remote shell command.
private func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// The three commands that deliver one meeting folder: make the staging dir,
/// scp the files into it, then atomically replace the target folder from
/// staging and write the `.complete` marker last.
public func deliveryPlan(_ target: DeliveryTarget, meetingID: String,
                         files: [URL]) -> (mkdir: [String], scp: [String], finalize: [String]) {
    let base = target.basePath
    let staging = "\(base)/.staging/\(meetingID)"
    let final = "\(base)/\(meetingID)"

    let mkdir = sshArguments(target, remoteCommand: "mkdir -p \(shellQuote(staging))")
    let scp = scpArguments(target, localFiles: files, remoteDirectory: staging)
    let finalizeCommand = [
        "mkdir -p \(shellQuote(base))",
        "rm -rf \(shellQuote(final))",
        "mv \(shellQuote(staging)) \(shellQuote(final))",
        "touch \(shellQuote(final + "/.complete"))",
    ].joined(separator: " && ")
    let finalize = sshArguments(target, remoteCommand: finalizeCommand)

    return (mkdir, scp, finalize)
}

/// Exponential backoff for delivery retries: 30s doubling, capped at one hour.
public func deliveryBackoff(attempts: Int) -> TimeInterval {
    guard attempts > 0 else { return 30 }
    let seconds = 30.0 * pow(2.0, Double(attempts - 1))
    return min(seconds, 3600)
}

/// A meeting waiting to be delivered, with its retry bookkeeping.
public struct PendingDelivery: Equatable, Sendable, Codable {
    public let meetingID: String
    public let folder: URL
    public var attempts: Int
    public var nextAttemptAt: Date

    public init(meetingID: String, folder: URL, attempts: Int, nextAttemptAt: Date) {
        self.meetingID = meetingID
        self.folder = folder
        self.attempts = attempts
        self.nextAttemptAt = nextAttemptAt
    }
}

/// The set of meetings pending delivery, with backoff-scheduled retries.
public struct DeliveryQueue: Equatable, Sendable, Codable {
    private var items: [PendingDelivery]

    public init(items: [PendingDelivery] = []) {
        self.items = items
    }

    public mutating func enqueue(_ item: PendingDelivery) {
        if let i = items.firstIndex(where: { $0.meetingID == item.meetingID }) {
            items[i] = item
        } else {
            items.append(item)
        }
    }

    public mutating func markDelivered(_ meetingID: String) {
        items.removeAll { $0.meetingID == meetingID }
    }

    public mutating func markFailed(_ meetingID: String, now: Date) {
        guard let i = items.firstIndex(where: { $0.meetingID == meetingID }) else { return }
        items[i].attempts += 1
        items[i].nextAttemptAt = now.addingTimeInterval(deliveryBackoff(attempts: items[i].attempts))
    }

    /// Items whose next attempt is due at or before `now`.
    public func due(now: Date) -> [PendingDelivery] {
        items.filter { $0.nextAttemptAt <= now }
    }

    public var all: [PendingDelivery] { items }
}

/// Load the persisted delivery queue. A missing or corrupt file yields an empty queue
/// rather than throwing, so a bad file never blocks app launch.
public func loadDeliveryQueue(from url: URL) -> DeliveryQueue {
    guard let data = try? Data(contentsOf: url),
          let queue = try? JSONDecoder().decode(DeliveryQueue.self, from: data) else {
        return DeliveryQueue()
    }
    return queue
}

/// Persist the delivery queue atomically.
public func saveDeliveryQueue(_ queue: DeliveryQueue, to url: URL) throws {
    let data = try JSONEncoder().encode(queue)
    try data.write(to: url, options: .atomic)
}
