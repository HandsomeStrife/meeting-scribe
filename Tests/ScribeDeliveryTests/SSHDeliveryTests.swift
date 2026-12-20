import XCTest
@testable import ScribeDelivery
import ScribeCore

/// Helpers that shell out to ssh for the live integration test.
enum SSHTestEnv {
    static var cerberusReachable: Bool {
        shell("/usr/bin/ssh", ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "cerberus", "true"]).status == 0
    }

    static func remoteExists(_ path: String) -> Bool {
        shell("/usr/bin/ssh", ["cerberus", "test -e \(shellQuote(path))"]).status == 0
    }

    static func remove(_ path: String) {
        _ = shell("/usr/bin/ssh", ["cerberus", "rm -rf \(shellQuote(path))"])
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    @discardableResult
    static func shell(_ launch: String, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launch)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try? p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}

final class SSHDeliveryTests: XCTestCase {

    private func makeLocalMeetingFolder(_ id: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scribe-local-\(UUID().uuidString)/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["transcript.md", "transcript.json", "meta.json"] {
            try "{}".write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return dir
    }

    func test_deliver_missingFile_throws() async throws {
        let empty = FileManager.default.temporaryDirectory
            .appendingPathComponent("scribe-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let target = DeliveryTarget(hostAlias: "cerberus", basePath: "/tmp/never",
                                    sshConfigPath: nil, identityFile: nil)
        do {
            try await SSHDelivery(target: target).deliver(meetingFolder: empty, meetingID: "x")
            XCTFail("expected missingFile")
        } catch let error as DeliveryError {
            guard case .missingFile = error else { return XCTFail("wrong error: \(error)") }
        }
    }

    func test_deliver_toReachableHost_producesCompleteFolder() async throws {
        try XCTSkipUnless(SSHTestEnv.cerberusReachable, "cerberus not reachable over ssh")
        let meetingID = "20261220-000000-it"
        let root = "/tmp/scribe-it-\(UUID().uuidString)"
        let base = "\(root)/incoming"
        defer { SSHTestEnv.remove(root) }

        let target = DeliveryTarget(hostAlias: "cerberus", basePath: base,
                                    sshConfigPath: nil, identityFile: nil, connectTimeoutSeconds: 15)
        let folder = try makeLocalMeetingFolder(meetingID)

        try await SSHDelivery(target: target).deliver(meetingFolder: folder, meetingID: meetingID)

        XCTAssertTrue(SSHTestEnv.remoteExists("\(base)/\(meetingID)/.complete"))
        XCTAssertTrue(SSHTestEnv.remoteExists("\(base)/\(meetingID)/meta.json"))
        XCTAssertFalse(SSHTestEnv.remoteExists("\(base)/.staging/\(meetingID)"),
                       "staging dir should have been moved, not left behind")
    }
}
