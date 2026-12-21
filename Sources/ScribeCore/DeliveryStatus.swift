import Foundation

/// Where a meeting's transcript stands with respect to cerberus delivery.
public enum DeliveryState: String, Codable, Sendable {
    case local      // produced locally, not yet delivered
    case delivered  // successfully uploaded under the contract
    case failed     // an upload was attempted and failed; will be retried
}

/// The `status.json` written alongside each meeting's contract files. Owned here so the
/// one file shape lives in one place (Stage 1 wrote a constant `{"state":"local"}`).
public struct StatusDoc: Codable, Equatable, Sendable {
    public var state: DeliveryState
    public var attempts: Int
    public var lastError: String?

    public init(state: DeliveryState, attempts: Int = 0, lastError: String? = nil) {
        self.state = state
        self.attempts = attempts
        self.lastError = lastError
    }

    enum CodingKeys: String, CodingKey {
        case state
        case attempts
        case lastError = "last_error"
    }
}

/// Write `status.json` into a meeting folder, atomically.
public func writeStatus(_ doc: StatusDoc, toFolder folder: URL) throws {
    let data = try scribeJSONEncoder().encode(doc)
    try data.write(to: folder.appendingPathComponent("status.json"), options: .atomic)
}

/// Read `status.json` from a meeting folder; nil when absent or malformed.
public func readStatus(inFolder folder: URL) -> StatusDoc? {
    let url = folder.appendingPathComponent("status.json")
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(StatusDoc.self, from: data)
}
