import XCTest
import AVFoundation
@testable import ScribeAudio

final class MicRecorderTests: XCTestCase {
    private func tmpWav() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
    }

    func test_micRecorder_configurationChangeDoesNotCrashOrStop() throws {
        try XCTSkipUnless(AudioTestEnv.micAvailable, "microphone not authorised")
        let url = tmpWav()
        defer { try? FileManager.default.removeItem(at: url) }

        let r = MicRecorder()
        try r.start(writingTo: url)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: nil)
        Thread.sleep(forTimeInterval: 0.5)
        let res = r.stop()
        XCTAssertGreaterThan(res.frameCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: res.url.path))
    }
}
