import XCTest
@testable import ScribeAudio

final class AudioCaptureTests: XCTestCase {
    func test_capture_producesBothTracksAndWallClockBounds() async throws {
        let capturable = await AudioTestEnv.toneAppCapturable()
        try XCTSkipUnless(AudioTestEnv.micAvailable && capturable,
                          "needs microphone, Screen Recording, and a running capturable \(AudioTestEnv.toneAppBundleID)")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let capture = AudioCapture()
        try await capture.start(appBundleID: AudioTestEnv.toneAppBundleID, into: dir)
        try await Task.sleep(for: .seconds(2))
        let result = try await capture.stop()

        XCTAssertTrue(FileManager.default.fileExists(atPath: result.micURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.themURL.path))
        XCTAssertGreaterThan(result.endedAt, result.startedAt)
    }
}
