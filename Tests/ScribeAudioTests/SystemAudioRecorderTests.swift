import XCTest
@testable import ScribeAudio

final class SystemAudioRecorderTests: XCTestCase {
    func test_systemAudio_recordsChosenAppToValidWav() async throws {
        let capturable = await AudioTestEnv.toneAppCapturable()
        try XCTSkipUnless(capturable,
                          "needs Screen Recording and a running capturable \(AudioTestEnv.toneAppBundleID)")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let r = SystemAudioRecorder()
        try await r.start(appBundleID: AudioTestEnv.toneAppBundleID, writingTo: url)
        try await Task.sleep(for: .seconds(2))
        let res = await r.stop()
        XCTAssertGreaterThan(res.frameCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: res.url.path))
    }
}
