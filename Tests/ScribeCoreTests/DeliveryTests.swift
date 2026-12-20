import XCTest
@testable import ScribeCore

final class DeliveryTests: XCTestCase {

    private func target(base: String = "/srv/apps/transcripts/storage/incoming",
                        config: String? = "/Users/dan/.ssh/config",
                        identity: String? = nil) -> DeliveryTarget {
        DeliveryTarget(hostAlias: "cerberus", basePath: base,
                       sshConfigPath: config, identityFile: identity, connectTimeoutSeconds: 15)
    }

    func test_sshArguments_includeConfigBatchAndTimeout() {
        let a = sshArguments(target(), remoteCommand: "echo hi")
        XCTAssertEqual(a.first, "-F")
        XCTAssertTrue(a.contains("/Users/dan/.ssh/config"))
        XCTAssertTrue(a.contains("BatchMode=yes"))
        XCTAssertTrue(a.contains("ConnectTimeout=15"))
        XCTAssertTrue(a.contains("cerberus"))
        XCTAssertEqual(a.last, "echo hi")
    }

    func test_sshArguments_includeIdentityWhenGiven_omitConfigWhenNil() {
        let a = sshArguments(target(config: nil, identity: "/Users/dan/.ssh/id_ed25519"),
                             remoteCommand: "true")
        XCTAssertFalse(a.contains("-F"))
        XCTAssertTrue(a.contains("-i"))
        XCTAssertTrue(a.contains("/Users/dan/.ssh/id_ed25519"))
    }

    func test_scpArguments_targetRemoteDirectoryOnHost() {
        let a = scpArguments(target(), localFiles: [URL(fileURLWithPath: "/x/meta.json")],
                             remoteDirectory: "/srv/apps/transcripts/storage/incoming/.staging/m1")
        XCTAssertTrue(a.contains("/x/meta.json"))
        XCTAssertEqual(a.last, "cerberus:/srv/apps/transcripts/storage/incoming/.staging/m1/")
    }

    func test_deliveryPlan_stagesThenAtomicMoveThenComplete() {
        let plan = deliveryPlan(target(base: "/b"), meetingID: "m1",
                                files: [URL(fileURLWithPath: "/x/meta.json")])
        XCTAssertEqual(plan.scp.last, "cerberus:/b/.staging/m1/")
        let finalize = plan.finalize.last!
        XCTAssertTrue(finalize.contains("/b/.staging/m1"))
        XCTAssertTrue(finalize.contains("/b/m1"))
        XCTAssertTrue(finalize.contains(".complete"))
        XCTAssertTrue(plan.mkdir.last!.contains("/b/.staging/m1"))
    }

    func test_backoff_growsAndCaps() {
        XCTAssertEqual(deliveryBackoff(attempts: 1), 30, accuracy: 0.001)
        XCTAssertGreaterThan(deliveryBackoff(attempts: 4), deliveryBackoff(attempts: 2))
        XCTAssertLessThanOrEqual(deliveryBackoff(attempts: 20), 3600)
    }

    func test_queue_markFailedSchedulesFutureRetry_dueFiltersByTime() {
        var q = DeliveryQueue()
        let now = Date()
        q.enqueue(PendingDelivery(meetingID: "m1", folder: URL(fileURLWithPath: "/f"),
                                  attempts: 0, nextAttemptAt: now))
        XCTAssertEqual(q.due(now: now).map(\.meetingID), ["m1"])

        q.markFailed("m1", now: now)
        XCTAssertTrue(q.due(now: now).isEmpty)
        XCTAssertEqual(q.due(now: now.addingTimeInterval(31)).map(\.meetingID), ["m1"])

        q.markDelivered("m1")
        XCTAssertTrue(q.due(now: now.addingTimeInterval(10_000)).isEmpty)
    }
}
