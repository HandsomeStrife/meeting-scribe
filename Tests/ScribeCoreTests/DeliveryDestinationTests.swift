import XCTest
@testable import ScribeCore

final class DeliveryDestinationTests: XCTestCase {

    func test_layout_computesSiblingStagingAndFinal() {
        let base = URL(fileURLWithPath: "/x/incoming", isDirectory: true)
        let l = LocalDeliveryLayout(base: base, meetingID: "20261221-101639-meeting")
        XCTAssertEqual(l.finalFolder.path, "/x/incoming/20261221-101639-meeting")
        XCTAssertEqual(l.inBaseStagingFolder.path, "/x/incoming/.scribe-staging-20261221-101639-meeting")
    }

    func test_resolve_sshMode_buildsTarget() {
        let d = resolveDeliveryDestination(mode: "ssh", host: "cerberus",
            path: "/srv/apps/transcripts/storage/incoming", sshConfigPath: nil,
            identityFile: nil, localFolderPath: "")
        XCTAssertEqual(d, .ssh(DeliveryTarget(hostAlias: "cerberus",
            basePath: "/srv/apps/transcripts/storage/incoming", sshConfigPath: nil, identityFile: nil)))
    }

    func test_resolve_localMode_withPath_isLocalFolder() {
        let d = resolveDeliveryDestination(mode: "local", host: "", path: "", sshConfigPath: nil,
            identityFile: nil, localFolderPath: "/Users/dan/Dropbox/Transcripts")
        XCTAssertEqual(d, .localFolder(URL(fileURLWithPath: "/Users/dan/Dropbox/Transcripts")))
    }

    func test_resolve_localMode_emptyPath_isNilUnconfigured() {
        XCTAssertNil(resolveDeliveryDestination(mode: "local", host: "", path: "",
            sshConfigPath: nil, identityFile: nil, localFolderPath: "   "))
    }
}
