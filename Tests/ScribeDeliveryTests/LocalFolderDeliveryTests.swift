import XCTest
@testable import ScribeDelivery
import ScribeCore

final class LocalFolderDeliveryTests: XCTestCase {

    private let fm = FileManager.default

    /// A fresh, unique tmp directory URL (not created on disk).
    private func tmp() -> URL {
        fm.temporaryDirectory.appendingPathComponent("scribe-lfd-\(UUID().uuidString)", isDirectory: true)
    }

    /// A meeting folder on disk with the three contract files.
    private func makeMeetingFolder(_ id: String) throws -> URL {
        let dir = tmp().appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["transcript.md", "transcript.json", "meta.json"] {
            try "{}".write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return dir
    }

    func test_deliver_toMissingBase_createsAndRevealsComplete() async throws {       // RF1
        let base = tmp().appendingPathComponent("incoming", isDirectory: true)       // does NOT exist yet
        let folder = try makeMeetingFolder("20261221-1")
        try await LocalFolderDelivery(base: base, stagingRoot: tmp())
            .deliver(meetingFolder: folder, meetingID: "20261221-1")
        let out = base.appendingPathComponent("20261221-1")
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent(".complete").path))
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent("meta.json").path))
    }

    func test_deliver_missingContractFile_throwsMissingFile() async throws {
        let empty = tmp(); try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        do {
            try await LocalFolderDelivery(base: tmp(), stagingRoot: tmp())
                .deliver(meetingFolder: empty, meetingID: "x")
            XCTFail("expected missingFile")
        } catch let e as DeliveryError {
            guard case .missingFile = e else { return XCTFail("wrong error: \(e)") }
        }
    }

    func test_deliver_unwritableBase_throwsLocalFailure() async throws {             // RF2
        let fileAsParent = tmp()
        try fm.createDirectory(at: fileAsParent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "x".write(to: fileAsParent, atomically: true, encoding: .utf8)
        let base = fileAsParent.appendingPathComponent("incoming", isDirectory: true)   // parent is a file
        let folder = try makeMeetingFolder("y")
        do {
            try await LocalFolderDelivery(base: base, stagingRoot: tmp())
                .deliver(meetingFolder: folder, meetingID: "y")
            XCTFail("expected localFailure")
        } catch let e as DeliveryError {
            guard case .localFailure = e else { return XCTFail("wrong error: \(e)") }
        }
    }

    func test_deliver_clearsStaleStaging() async throws {                            // RF3
        let base = tmp().appendingPathComponent("incoming", isDirectory: true)
        let layout = LocalDeliveryLayout(base: base, meetingID: "z")
        try fm.createDirectory(at: layout.inBaseStagingFolder, withIntermediateDirectories: true)
        try "junk".write(to: layout.inBaseStagingFolder.appendingPathComponent("old.txt"),
                         atomically: true, encoding: .utf8)
        let folder = try makeMeetingFolder("z")
        try await LocalFolderDelivery(base: base, stagingRoot: tmp(), useInBaseStaging: { _, _ in true })
            .deliver(meetingFolder: folder, meetingID: "z")
        let out = base.appendingPathComponent("z")
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("old.txt").path))
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent(".complete").path))
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent("meta.json").path))
    }

    func test_redelivery_replacesAtomically() async throws {                         // RF4
        let base = tmp().appendingPathComponent("incoming", isDirectory: true)
        let staging = tmp()
        let d = LocalFolderDelivery(base: base, stagingRoot: staging)
        try await d.deliver(meetingFolder: try makeMeetingFolder("r"), meetingID: "r")
        try await d.deliver(meetingFolder: try makeMeetingFolder("r"), meetingID: "r")   // again
        let out = base.appendingPathComponent("r")
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent(".complete").path))
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent("meta.json").path))
        // The staging dir actually used (under stagingRoot, same volume) is consumed by the
        // reveal, so nothing leaks there. The in-base sibling was never used on this path.
        XCTAssertFalse(fm.fileExists(atPath: staging.appendingPathComponent("r").path))
        XCTAssertFalse(fm.fileExists(atPath: LocalDeliveryLayout(base: base, meetingID: "r").inBaseStagingFolder.path))
    }

    func test_redelivery_inBaseStaging_consumed() async throws {                     // RF4 (in-base path)
        let base = tmp().appendingPathComponent("incoming", isDirectory: true)
        let d = LocalFolderDelivery(base: base, stagingRoot: tmp(), useInBaseStaging: { _, _ in true })
        try await d.deliver(meetingFolder: try makeMeetingFolder("r2"), meetingID: "r2")
        try await d.deliver(meetingFolder: try makeMeetingFolder("r2"), meetingID: "r2")   // again
        let out = base.appendingPathComponent("r2")
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent(".complete").path))
        XCTAssertFalse(fm.fileExists(atPath: LocalDeliveryLayout(base: base, meetingID: "r2").inBaseStagingFolder.path))
    }
}
