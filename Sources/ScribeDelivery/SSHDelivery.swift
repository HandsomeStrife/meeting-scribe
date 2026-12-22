import Foundation
import ScribeCore

public enum DeliveryError: Error, Equatable {
    case missingFile(String)
    case commandFailed(command: String, stderr: String)
    /// A local-folder delivery step failed. `underlying` is the description of the
    /// thrown error, kept as a String so the enum stays Equatable.
    case localFailure(path: String, underlying: String)
}

/// Delivers a finished meeting folder to the destination host over ssh/scp,
/// using the command plans built in ScribeCore. The three contract files are
/// staged then atomically moved into place with a `.complete` marker.
public struct SSHDelivery: MeetingDelivery, Sendable {
    private let target: DeliveryTarget
    private static let contractFiles = ["transcript.md", "transcript.json", "meta.json"]

    public init(target: DeliveryTarget) {
        self.target = target
    }

    public func deliver(meetingFolder: URL, meetingID: String) async throws {
        let files: [URL] = try Self.contractFiles.map {
            let url = meetingFolder.appendingPathComponent($0)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw DeliveryError.missingFile($0)
            }
            return url
        }

        let plan = deliveryPlan(target, meetingID: meetingID, files: files)
        try run("/usr/bin/ssh", plan.mkdir)
        try run("/usr/bin/scp", plan.scp)
        try run("/usr/bin/ssh", plan.finalize)
    }

    private func run(_ launchPath: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments

        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = Pipe()

        try process.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let stderr = String(data: errData, encoding: .utf8) ?? ""
            throw DeliveryError.commandFailed(
                command: "\(launchPath) \(arguments.joined(separator: " "))",
                stderr: stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
