import Foundation
import AVFoundation
import CoreGraphics

/// Gates hardware/permission-bound audio tests so they skip cleanly where the
/// capability is unavailable, and run for real where it is granted.
enum AudioTestEnv {
    static var micAvailable: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static var screenRecordingGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// An app whose audio the system-audio tests capture. Override with SCRIBE_TEST_AUDIO_APP.
    static var toneAppBundleID: String {
        ProcessInfo.processInfo.environment["SCRIBE_TEST_AUDIO_APP"] ?? "com.apple.Music"
    }
}
